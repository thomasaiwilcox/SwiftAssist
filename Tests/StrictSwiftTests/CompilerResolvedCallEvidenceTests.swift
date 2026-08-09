import Foundation
import XCTest
@testable import SwiftAssistCore

extension CompilerEvidenceTests {
    func testSchema3ResolvedCoverageRequiresHashBoundCompleteness() throws {
        let fixture = try makeFixture(
            source: "func run() async {}\n",
            coverageRuleIds: ["main-actor-blocking"],
            findings: [],
            loadStore: false
        )
        defer { fixture.cleanup() }
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: fixture.manifestURL))
                as? [String: Any]
        )
        var invocations = try XCTUnwrap(object["invocations"] as? [[String: Any]])
        invocations[0].removeValue(forKey: "resolvedCallsSHA256")
        invocations[0].removeValue(forKey: "resolvedCallsComplete")
        object["invocations"] = invocations
        try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)

        XCTAssertThrowsError(try CompilerEvidenceStore.load(
            from: fixture.manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("complete hash-bound resolved-call export"))
        }
    }

    func testSchema2ResolvedCallManifestRemainsReadable() throws {
        let fixture = try makeFixture(
            source: "func run() async {}\n",
            coverageRuleIds: ["main-actor-blocking"],
            findings: [
                CompilerDiagnosticEvidence(
                    ruleId: "main-actor-blocking",
                    invocationId: "compile-app",
                    factKind: .resolvedCall,
                    declarationUSR: "s:4Test3runyyYaF",
                    message: "blocking call on MainActor",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1,
                    supportingContext: [
                        "isMainActorIsolated": "true",
                        "knownBlockingAPI": "true",
                    ]
                ),
            ],
            loadStore: false
        )
        defer { fixture.cleanup() }
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: fixture.manifestURL))
                as? [String: Any]
        )
        object["schema"] = 2
        var invocations = try XCTUnwrap(object["invocations"] as? [[String: Any]])
        invocations[0].removeValue(forKey: "resolvedCallsSHA256")
        invocations[0].removeValue(forKey: "resolvedCallsComplete")
        object["invocations"] = invocations
        try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)

        let store = try CompilerEvidenceStore.load(
            from: fixture.manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds
        )
        XCTAssertTrue(store.covers(ruleId: "main-actor-blocking", sourceFile: fixture.sourceFile))
    }

    func testSchema2SourceKitExportDirectlyCoversOnlyMainActorBlocking() async throws {
        let fixture = try makeResolvedCallArtifactFixture(calls: [])
        defer { fixture.cleanup() }
        let store = try loadResolvedCallArtifact(fixture)

        XCTAssertTrue(store.covers(
            ruleId: "main-actor-blocking",
            sourceFile: fixture.sourceFile
        ))
        XCTAssertFalse(store.covers(
            ruleId: "critical-section-await",
            sourceFile: fixture.sourceFile
        ))
        XCTAssertFalse(store.fullyCovers(
            ruleIds: ["main-actor-blocking", "critical-section-await"],
            sourceFiles: [fixture.sourceFile]
        ))

        let context = AnalysisContext(configuration: .default, projectRoot: fixture.root)
        context.setCompilerEvidence(store)
        let engine = try RuleEngine(rules: [MainActorBlockingRule()])
        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: .default
        )
        XCTAssertTrue(findings.isEmpty)
        XCTAssertTrue(context.skippedRules.isEmpty)
        XCTAssertFalse(context.capabilities.contains(.compiler))
    }

    func testSchema2SourceKitFindingBecomesDeterministicCompilerEvidence() throws {
        let fixture = try makeResolvedCallArtifactFixture(calls: [
            CompilerResolvedCall(
                ruleId: "main-actor-blocking",
                declarationUSR: "c:objc(cs)NSThread(cm)sleepForTimeInterval:",
                message: "blocking call in MainActor-isolated code",
                file: "Sources/App.swift",
                line: 1,
                column: 1,
                matchedConstruct: "Thread.sleep(forTimeInterval: 1)",
                supportingContext: [
                    "isMainActorIsolated": "true",
                    "knownBlockingAPI": "true",
                ]
            ),
        ])
        defer { fixture.cleanup() }
        let store = try loadResolvedCallArtifact(fixture)

        let finding = try XCTUnwrap(store.violations(
            ruleId: "main-actor-blocking",
            sourceFile: fixture.sourceFile,
            category: .concurrency,
            severity: .warning
        ).first)
        XCTAssertEqual(finding.evidence, .deterministic)
        XCTAssertEqual(finding.provenance, .compiler)
        XCTAssertTrue(finding.gateable)
        XCTAssertEqual(
            finding.supportingContext["compilerEvidenceKind"],
            CompilerResolvedCallArtifact.formatIdentifier
        )
        XCTAssertEqual(finding.supportingContext["moduleName"], "SourceKit")
        XCTAssertEqual(finding.supportingContext["buildMetadataSHA256"], fixture.buildHash)
    }

    func testDirectResolvedCallEvidenceRejectsStaleAuthorityBindings() throws {
        let fixture = try makeResolvedCallArtifactFixture(calls: [])
        defer { fixture.cleanup() }

        let decoded = try JSONDecoder().decode(
            CompilerResolvedCallArtifact.self,
            from: fixture.artifactData
        )
        let staleSourceArtifact = CompilerResolvedCallArtifact(
            schema: decoded.schema,
            provenance: decoded.provenance,
            sources: [CompilerEvidenceSource(
                path: "Sources/App.swift",
                sha256: String(repeating: "c", count: 64)
            )],
            coveredRuleIds: decoded.coveredRuleIds,
            calls: decoded.calls
        )
        XCTAssertThrowsError(try CompilerEvidenceStore.loadResolvedCallArtifact(
            try JSONEncoder().encode(staleSourceArtifact),
            path: fixture.artifactURL.path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: fixture.swiftVersion,
            currentBuildMetadataSHA256: fixture.buildHash
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("source hash mismatch"))
        }

        XCTAssertThrowsError(try CompilerEvidenceStore.loadResolvedCallArtifact(
            fixture.artifactData,
            path: fixture.artifactURL.path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: fixture.swiftVersion,
            currentBuildMetadataSHA256: String(repeating: "b", count: 64)
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("build metadata does not match"))
        }

        XCTAssertThrowsError(try CompilerEvidenceStore.loadResolvedCallArtifact(
            fixture.artifactData,
            path: fixture.artifactURL.path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: "6.2.0",
            currentBuildMetadataSHA256: fixture.buildHash
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("Swift version does not match"))
        }
    }

    func testDirectResolvedCallEvidenceRejectsLegacyAndUnownedRuleCoverage() throws {
        let fixture = try makeResolvedCallArtifactFixture(calls: [])
        defer { fixture.cleanup() }
        let legacy = CompilerResolvedCallArtifact(schema: 1, calls: [])
        let legacyData = try JSONEncoder().encode(legacy)
        XCTAssertThrowsError(try CompilerEvidenceStore.loadResolvedCallArtifact(
            legacyData,
            path: fixture.artifactURL.path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: fixture.swiftVersion,
            currentBuildMetadataSHA256: fixture.buildHash
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("requires a schema-2"))
        }

        let criticalFixture = try makeResolvedCallArtifactFixture(calls: [
            CompilerResolvedCall(
                ruleId: "critical-section-await",
                declarationUSR: "s:4Test3runyyYaF",
                message: "await in critical section",
                file: "Sources/App.swift",
                line: 1,
                column: 1,
                supportingContext: [
                    "lockDeclarationUSR": "s:Foundation.NSLock",
                    "lockScope": "1:1-1:20",
                ]
            ),
        ])
        defer { criticalFixture.cleanup() }
        XCTAssertThrowsError(try loadResolvedCallArtifact(criticalFixture)) { error in
            XCTAssertTrue(error.localizedDescription.contains("outside declared artifact coverage"))
        }
    }

    func testSchema3SourceKitExportDirectlyCoversCriticalSectionAwait() throws {
        let fixture = try makeResolvedCallArtifactFixture(
            schema: 3,
            coveredRuleIds: ["critical-section-await", "main-actor-blocking"],
            calls: [
                CompilerResolvedCall(
                    ruleId: "critical-section-await",
                    declarationUSR: "s:4Test7refreshyyYaF",
                    message: "suspension while a lock is held",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1,
                    matchedConstruct: "await refresh()",
                    supportingContext: [
                        "knownCriticalSectionAPI": "true",
                        "lockDeclarationUSR": "c:objc(cs)NSLock(im)lock",
                        "lockInstanceUSR": "s:4Test4lock33_instance",
                        "lockScope": "Sources/App.swift:1:1-1:25",
                    ]
                ),
            ]
        )
        defer { fixture.cleanup() }

        let store = try loadResolvedCallArtifact(fixture)

        XCTAssertTrue(store.covers(
            ruleId: "critical-section-await",
            sourceFile: fixture.sourceFile
        ))
        XCTAssertTrue(store.covers(
            ruleId: "main-actor-blocking",
            sourceFile: fixture.sourceFile
        ))
        let finding = try XCTUnwrap(store.violations(
            ruleId: "critical-section-await",
            sourceFile: fixture.sourceFile,
            category: .concurrency,
            severity: .error
        ).first)
        XCTAssertEqual(finding.provenance, .compiler)
        XCTAssertTrue(finding.gateable)
    }

    func testSchema3DirectExportRejectsMalformedCoverageAndUnprovenLockFacts() throws {
        let malformedCoverage = try makeResolvedCallArtifactFixture(
            schema: 3,
            coveredRuleIds: ["main-actor-blocking", "critical-section-await"],
            calls: []
        )
        defer { malformedCoverage.cleanup() }
        XCTAssertThrowsError(try loadResolvedCallArtifact(malformedCoverage)) { error in
            XCTAssertTrue(error.localizedDescription.contains(
                "coveredRuleIds must be a non-empty, sorted subset"
            ))
        }

        let unprovenLock = try makeResolvedCallArtifactFixture(
            schema: 3,
            coveredRuleIds: ["critical-section-await"],
            calls: [CompilerResolvedCall(
                ruleId: "critical-section-await",
                declarationUSR: "s:4Test7refreshyyYaF",
                message: "suspension while a lock is held",
                file: "Sources/App.swift",
                line: 1,
                column: 1,
                supportingContext: [
                    "lockDeclarationUSR": "c:objc(cs)NSLock(im)lock",
                    "lockScope": "Sources/App.swift:1:1-1:25",
                ]
            )]
        )
        defer { unprovenLock.cleanup() }
        XCTAssertThrowsError(try loadResolvedCallArtifact(unprovenLock)) { error in
            XCTAssertTrue(error.localizedDescription.contains(
                "knownCriticalSectionAPI=true and lockInstanceUSR"
            ))
        }
    }

}
