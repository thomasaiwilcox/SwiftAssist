import Foundation
import XCTest
@testable import SwiftAssistCore

extension EvidenceProductionTests {
    func testCompilerProducerNormalizesOnlyStableMappedDiagnosticIDs() throws {
        let fixture = try CompilerProductionFixture()
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                ),
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "unrelated_diagnostic",
                    ruleId: "actor-isolation"
                ),
            ],
            invocations: [fixture.invocation]
        )
        let manifest = try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )
        let invocation = try XCTUnwrap(manifest.invocations.first)
        let finding = try XCTUnwrap(manifest.findings.first)

        XCTAssertEqual(manifest.findings.count, 1)
        XCTAssertEqual(finding.ruleId, "deprecated-api")
        XCTAssertEqual(finding.diagnosticId, "availability_deprecated")
        XCTAssertEqual(finding.message, "'oldAPI()' is deprecated: use currentAPI")
        XCTAssertEqual(finding.matchedConstruct, "oldAPI()")
        XCTAssertEqual(finding.supportingContext["compilerDiagnosticSeverity"], "warning")
        XCTAssertEqual(
            invocation.argumentsSHA256,
            try SHA256Digest.hexDigest(contentsOf: fixture.argumentsURL)
        )
        XCTAssertEqual(
            invocation.diagnosticsSHA256,
            try SHA256Digest.hexDigest(contentsOf: fixture.diagnosticsURL)
        )

        let manifestURL = fixture.root.appendingPathComponent("compiler-evidence.json")
        try encoded(manifest).write(to: manifestURL)
        let source = try SourceFile(url: fixture.sourceURL)
        _ = try CompilerEvidenceStore.load(
            from: manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [source],
            compilerRuleIds: compilerRuleIds
        )
    }

    func testCompilerProducerRejectsFailedInvocationCoverage() throws {
        let fixture = try CompilerProductionFixture(exitStatus: 1)
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [CompilerDiagnosticRuleMapping(
                diagnosticId: "availability_deprecated",
                ruleId: "deprecated-api"
            )],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("did not complete successfully"))
        }
    }

    func testCompilerProducerRejectsDiagnosticWithoutStableID() throws {
        let fixture = try CompilerProductionFixture(
            diagnostics: "Sources/App.swift:5:5: warning: oldAPI is deprecated\n"
        )
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) {
            XCTAssertTrue($0.localizedDescription.contains("lacks a stable diagnostic ID"))
        }
    }

    func testCompilerProducerRejectsMissingDeterministicFlags() throws {
        let fixture = try CompilerProductionFixture(
            arguments: ["swiftc", "-typecheck", "Sources/App.swift"]
        )
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) {
            XCTAssertTrue($0.localizedDescription.contains("-debug-diagnostic-names"))
        }
    }

    func testCompilerProducerUsesEffectiveLastDiagnosticOption() throws {
        let fixture = try CompilerProductionFixture(arguments: [
            "swiftc", "-typecheck", "Sources/App.swift", "-debug-diagnostic-names",
            "-diagnostic-style=llvm", "-locale=en", "-locale", "fr",
        ])
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) {
            XCTAssertTrue($0.localizedDescription.contains("-locale en"))
        }
    }

    func testCompilerProducerLeavesUnmappedShadowedNameClean() throws {
        let fixture = try CompilerProductionFixture(
            diagnostics: "Sources/App.swift:2:1: warning: fixture warning [fixture_warning]\n"
        )
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        let manifest = try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )
        XCTAssertTrue(manifest.findings.isEmpty)
        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["deprecated-api"])
    }

    func testCompilerProducerBindsCompleteResolvedCallExport() throws {
        let fixture = try CompilerProductionFixture(diagnostics: "")
        defer { fixture.cleanup() }
        let artifact = CompilerResolvedCallArtifact(schema: 1, calls: [
            CompilerResolvedCall(
                ruleId: "main-actor-blocking",
                declarationUSR: "s:10Foundation6ThreadC5sleep8forTimeIntervalySd_tFZ",
                message: "blocking call from MainActor-isolated code",
                file: "Sources/App.swift",
                line: 5,
                column: 5,
                matchedConstruct: "oldAPI()",
                supportingContext: [
                    "isMainActorIsolated": "true",
                    "knownBlockingAPI": "true",
                ]
            ),
        ])
        let artifactData = try encoded(artifact)
        try artifactData.write(to: fixture.root.appendingPathComponent("Exports/resolved-calls.json"))
        let invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            resolvedCalls: "Exports/resolved-calls.json",
            resolvedCallsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["main-actor-blocking"]
        )
        let manifest = try CompilerEvidenceProducer.generate(
            spec: CompilerEvidenceGenerationSpec(
                producer: "swiftassist-tests/resolved-call-exporter",
                diagnosticMappings: [],
                invocations: [invocation]
            ),
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )

        XCTAssertEqual(manifest.schema, 3)
        XCTAssertEqual(manifest.invocations.first?.resolvedCallsSHA256, SHA256Digest.hexDigest(artifactData))
        XCTAssertEqual(manifest.invocations.first?.resolvedCallsComplete, true)
        XCTAssertEqual(manifest.findings.map(\.factKind), [.resolvedCall])
        XCTAssertEqual(manifest.findings.first?.declarationUSR, artifact.calls.first?.declarationUSR)
    }

    func testCompilerProducerAcceptsCompleteEmptyResolvedCallExport() throws {
        let fixture = try CompilerProductionFixture(diagnostics: "")
        defer { fixture.cleanup() }
        let artifactData = try encoded(CompilerResolvedCallArtifact(schema: 1, calls: []))
        try artifactData.write(to: fixture.root.appendingPathComponent("Exports/resolved-calls.json"))
        let invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            resolvedCalls: "Exports/resolved-calls.json",
            resolvedCallsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["critical-section-await"]
        )
        let manifest = try CompilerEvidenceProducer.generate(
            spec: CompilerEvidenceGenerationSpec(
                producer: "swiftassist-tests/resolved-call-exporter",
                diagnosticMappings: [],
                invocations: [invocation]
            ),
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )

        XCTAssertTrue(manifest.findings.isEmpty)
        XCTAssertEqual(manifest.coverage.first?.ruleId, "critical-section-await")
        XCTAssertEqual(manifest.invocations.first?.resolvedCallsComplete, true)
    }

    func testCompilerProducerBindsSchema2ResolvedExportToExactInvocationSources() throws {
        let fixture = try CompilerProductionFixture(diagnostics: "")
        defer { fixture.cleanup() }
        let sourceData = try Data(contentsOf: fixture.sourceURL)
        let artifact = CompilerResolvedCallArtifact(
            schema: 2,
            provenance: CompilerResolvedCallExportProvenance(
                swiftVersion: "6.3.3",
                buildMetadataSHA256: String(repeating: "a", count: 64)
            ),
            sources: [CompilerEvidenceSource(
                path: "Sources/App.swift",
                sha256: SHA256Digest.hexDigest(sourceData)
            )],
            calls: []
        )
        try encoded(artifact).write(
            to: fixture.root.appendingPathComponent("Exports/resolved-calls.json")
        )
        let invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            resolvedCalls: "Exports/resolved-calls.json",
            resolvedCallsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["main-actor-blocking"]
        )

        let manifest = try CompilerEvidenceProducer.generate(
            spec: CompilerEvidenceGenerationSpec(
                producer: "swiftassist-tests/sourcekit-resolved-exporter",
                diagnosticMappings: [],
                invocations: [invocation]
            ),
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )

        XCTAssertTrue(manifest.findings.isEmpty)
        XCTAssertEqual(manifest.coverage.first?.ruleId, "main-actor-blocking")
    }

    func testCompilerProducerRejectsSchema2ResolvedExportWithStaleSourceHash() throws {
        let fixture = try CompilerProductionFixture(diagnostics: "")
        defer { fixture.cleanup() }
        let artifact = CompilerResolvedCallArtifact(
            schema: 2,
            provenance: CompilerResolvedCallExportProvenance(
                swiftVersion: "6.3.3",
                buildMetadataSHA256: String(repeating: "a", count: 64)
            ),
            sources: [CompilerEvidenceSource(
                path: "Sources/App.swift",
                sha256: String(repeating: "b", count: 64)
            )],
            calls: []
        )
        try encoded(artifact).write(
            to: fixture.root.appendingPathComponent("Exports/resolved-calls.json")
        )
        let invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            resolvedCalls: "Exports/resolved-calls.json",
            resolvedCallsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["main-actor-blocking"]
        )

        XCTAssertThrowsError(
            try CompilerEvidenceProducer.generate(
                spec: CompilerEvidenceGenerationSpec(
                    producer: "swiftassist-tests/sourcekit-resolved-exporter",
                    diagnosticMappings: [],
                    invocations: [invocation]
                ),
                projectRoot: fixture.root,
                compilerRuleIds: compilerRuleIds
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("do not match invocation"))
        }
    }

    func testCompilerProducerRejectsSchema3ResolvedCoverageEscalation() throws {
        let fixture = try CompilerProductionFixture(diagnostics: "")
        defer { fixture.cleanup() }
        let sourceData = try Data(contentsOf: fixture.sourceURL)
        let artifact = CompilerResolvedCallArtifact(
            schema: 3,
            provenance: CompilerResolvedCallExportProvenance(
                swiftVersion: "6.3.3",
                buildMetadataSHA256: String(repeating: "a", count: 64)
            ),
            sources: [CompilerEvidenceSource(
                path: "Sources/App.swift",
                sha256: SHA256Digest.hexDigest(sourceData)
            )],
            coveredRuleIds: ["main-actor-blocking"],
            calls: []
        )
        try encoded(artifact).write(
            to: fixture.root.appendingPathComponent("Exports/resolved-calls.json")
        )
        let invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            resolvedCalls: "Exports/resolved-calls.json",
            resolvedCallsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["critical-section-await"]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: CompilerEvidenceGenerationSpec(
                producer: "swiftassist-tests/sourcekit-resolved-exporter",
                diagnosticMappings: [],
                invocations: [invocation]
            ),
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains(
                "resolved-call coverage does not include critical-section-await"
            ))
        }
    }

    func testCompilerProducerRejectsResolvedCoverageWithoutCompleteExport() throws {
        let fixture = try CompilerProductionFixture(diagnostics: "")
        defer { fixture.cleanup() }
        let invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["main-actor-blocking"]
        )
        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: CompilerEvidenceGenerationSpec(
                producer: "swiftassist-tests/resolved-call-exporter",
                diagnosticMappings: [],
                invocations: [invocation]
            ),
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("requires a complete resolved-call export"))
        }
    }

    func testCompilerProducerRetainsSchema2DiagnosticCompatibility() throws {
        let fixture = try CompilerProductionFixture()
        defer { fixture.cleanup() }
        let manifest = try CompilerEvidenceProducer.generate(
            spec: CompilerEvidenceGenerationSpec(
                schema: 2,
                producer: "strictswift-tests/compiler-exporter",
                diagnosticMappings: [
                    CompilerDiagnosticRuleMapping(
                        diagnosticId: "availability_deprecated",
                        ruleId: "deprecated-api"
                    ),
                ],
                invocations: [fixture.invocation]
            ),
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )

        XCTAssertEqual(manifest.schema, 2)
        XCTAssertNil(manifest.invocations.first?.resolvedCallsSHA256)
        XCTAssertEqual(manifest.findings.count, 1)
    }

    func testCompilerProducerAndMergerUseTheSameInvocationFirstFindingOrder() throws {
        let fixture = try CompilerProductionFixture(
            diagnostics: "Sources/App.swift:5:5: warning: first [a_diagnostic]\n"
        )
        defer { fixture.cleanup() }
        let secondDiagnostics = fixture.root.appendingPathComponent("Exports/second-diagnostics.txt")
        try "Sources/App.swift:5:5: warning: second [z_diagnostic]\n".write(
            to: secondDiagnostics,
            atomically: true,
            encoding: .utf8
        )
        func invocation(id: String, diagnostics: String) -> CompilerEvidenceGenerationInvocation {
            CompilerEvidenceGenerationInvocation(
                id: id,
                moduleName: "App",
                compilerVersion: "Swift 6.3",
                arguments: "Exports/arguments.json",
                diagnostics: diagnostics,
                exitStatus: 0,
                diagnosticsComplete: true,
                sources: ["Sources/App.swift"],
                coveredRuleIds: ["deprecated-api"]
            )
        }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "a_diagnostic",
                    ruleId: "deprecated-api"
                ),
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "z_diagnostic",
                    ruleId: "deprecated-api"
                ),
            ],
            invocations: [
                invocation(id: "z-invocation", diagnostics: "Exports/diagnostics.txt"),
                invocation(id: "a-invocation", diagnostics: "Exports/second-diagnostics.txt"),
            ]
        )

        let produced = try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )
        let merged = try EvidenceManifestMerger.mergeCompiler([produced])

        XCTAssertEqual(produced.findings.map(\.invocationId), ["a-invocation", "z-invocation"])
        XCTAssertEqual(merged.findings.map(\.invocationId), produced.findings.map(\.invocationId))
    }

    func testMergeCombinesCoverageAndRejectsDuplicateIdentity() throws {
        let fixture = try CompilerProductionFixture()
        defer { fixture.cleanup() }
        let source = CompilerEvidenceSource(
            path: "Sources/App.swift",
            sha256: try SHA256Digest.hexDigest(contentsOf: fixture.sourceURL)
        )
        func manifest(
            id: String,
            ruleId: String,
            findings: [CompilerDiagnosticEvidence] = []
        ) -> CompilerEvidenceManifest {
            CompilerEvidenceManifest(
                producer: "fixture",
                invocations: [
                    CompilerInvocationEvidence(
                        id: id,
                        moduleName: "App",
                        compilerVersion: "Swift 6",
                        argumentsSHA256: SHA256Digest.hexDigest(id + "-args"),
                        diagnosticsSHA256: SHA256Digest.hexDigest(id + "-diagnostics"),
                        exitStatus: 0,
                        diagnosticsComplete: true,
                        sources: [source]
                    )
                ],
                coverage: [CompilerRuleCoverage(ruleId: ruleId, invocationIds: [id])],
                findings: findings
            )
        }

        let firstFinding = CompilerDiagnosticEvidence(
            ruleId: "deprecated-api",
            invocationId: "one",
            factKind: .diagnostic,
            diagnosticId: "fixture",
            message: "fixture",
            file: "Sources/App.swift",
            line: 1,
            column: 1,
            supportingContext: ["detail": "one"]
        )
        let distinctContext = CompilerDiagnosticEvidence(
            ruleId: "deprecated-api",
            invocationId: "one",
            factKind: .diagnostic,
            diagnosticId: "fixture",
            message: "fixture",
            file: "Sources/App.swift",
            line: 1,
            column: 1,
            supportingContext: ["detail": "two"]
        )
        let first = manifest(
            id: "one",
            ruleId: "deprecated-api",
            findings: [firstFinding, firstFinding, distinctContext]
        )
        let second = manifest(id: "two", ruleId: "deprecated-api")
        let merged = try EvidenceManifestMerger.mergeCompiler([second, first])
        XCTAssertEqual(merged.invocations.map(\.id), ["one", "two"])
        XCTAssertEqual(merged.coverage.first?.invocationIds, ["one", "two"])
        XCTAssertEqual(merged.findings.count, 2)

        XCTAssertThrowsError(try EvidenceManifestMerger.mergeCompiler([first, first])) {
            XCTAssertTrue($0.localizedDescription.contains("duplicate compiler evidence invocation ID"))
        }

        let legacy = CompilerEvidenceManifest(
            schema: 2,
            producer: "fixture",
            invocations: [],
            coverage: [],
            findings: []
        )
        XCTAssertThrowsError(try EvidenceManifestMerger.mergeCompiler([legacy, first])) {
            XCTAssertTrue($0.localizedDescription.contains("mixed schema-2/schema-3"))
        }
    }

    func testCompilerEvidenceBundleIsDeterministicAndRejectsDuplicateComponents() throws {
        func artifact(path: String) -> CompilerResolvedCallArtifact {
            CompilerResolvedCallArtifact(
                provenance: CompilerResolvedCallExportProvenance(
                    swiftVersion: "6.3.3",
                    buildMetadataSHA256: String(repeating: "a", count: 64)
                ),
                sources: [CompilerEvidenceSource(
                    path: path,
                    sha256: String(repeating: "b", count: 64)
                )],
                coveredRuleIds: ["main-actor-blocking"],
                calls: []
            )
        }
        let first = artifact(path: "Sources/First.swift")
        let second = artifact(path: "Sources/Second.swift")
        let forward = try EvidenceManifestMerger.bundleCompiler(
            manifests: [],
            resolvedCallArtifacts: [first, second]
        )
        let reversed = try EvidenceManifestMerger.bundleCompiler(
            manifests: [],
            resolvedCallArtifacts: [second, first]
        )

        XCTAssertEqual(try encoded(forward), try encoded(reversed))
        XCTAssertThrowsError(try EvidenceManifestMerger.bundleCompiler(
            manifests: [],
            resolvedCallArtifacts: [first, first]
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("components must be unique"))
        }
    }
}
