import Foundation
@testable import SwiftAssistCore
import XCTest

final class SwiftPMCompilerDiagnosticExporterTests: XCTestCase {
    func testExportsStableMappedDiagnosticFromSuccessfulModuleTypecheck() throws {
        let fixture = try DiagnosticCaptureFixture()
        defer { fixture.cleanup() }
        let diagnostic = fixture.sourceURL.path +
            ":2:1: warning: 'old()' is deprecated " +
            "[availability_deprecated] [#DeprecatedDeclaration]\n"

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["deprecated-api"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                XCTAssertTrue(arguments.contains("-emit-module"))
                XCTAssertTrue(arguments.contains("-o"))
                XCTAssertFalse(arguments.contains("-typecheck"))
                return .init(status: 0, output: Data(diagnostic.utf8))
            }
        )

        XCTAssertEqual(manifest.schema, 3)
        XCTAssertEqual(manifest.producer, "swiftassist-swiftpm-diagnostics/3.0.0")
        XCTAssertEqual(manifest.invocations.count, 1)
        XCTAssertEqual(manifest.invocations.first?.exitStatus, 0)
        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["deprecated-api"])
        XCTAssertEqual(manifest.findings.count, 1)
        XCTAssertEqual(manifest.findings.first?.diagnosticId, "availability_deprecated")
        XCTAssertEqual(manifest.findings.first?.file, "Sources/App.swift")
        XCTAssertEqual(manifest.findings.first?.matchedConstruct, "old()")
    }

    func testMapsImplementationOnlyLibraryEvolutionWarningToDeprecatedAPI() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        @_implementationOnly import Foundation
        func value() -> Int { 1 }
        """)
        defer { fixture.cleanup() }
        let diagnostic = fixture.sourceURL.path +
            ":1:22: warning: using '@_implementationOnly' without library evolution " +
            "[implementation_only_requires_library_evolution] [#ImplementationOnlyDeprecated]\n"

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["deprecated-api"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data(diagnostic.utf8))
            }
        )

        XCTAssertEqual(manifest.findings.map(\.ruleId), ["deprecated-api"])
        XCTAssertEqual(
            manifest.findings.first?.diagnosticId,
            "implementation_only_requires_library_evolution"
        )
        XCTAssertEqual(manifest.findings.first?.line, 1)
        XCTAssertEqual(manifest.findings.first?.file, "Sources/App.swift")
    }

    func testExportsCompilerProvenConcurrentLocalCaptureAsDataRace() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        func update(_ operation: @escaping @Sendable () -> Void) {
            operation()
        }
        """)
        defer { fixture.cleanup() }
        let diagnostic = fixture.sourceURL.path +
            ":2:5: warning: mutation of captured var 'value' in concurrently-executing code " +
            "[concurrent_access_of_local_capture] [#SendableClosureCaptures]\n"

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["data-race"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data(diagnostic.utf8))
            }
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["data-race"])
        XCTAssertEqual(manifest.findings.map(\.ruleId), ["data-race"])
        XCTAssertEqual(
            manifest.findings.map(\.diagnosticId),
            ["concurrent_access_of_local_capture"]
        )
    }

    func testRealCompilerExportsSwiftFiveDataRaceWarning() throws {
        let fixture = try DiagnosticCaptureFixture(
            source: """
            func accept(_ operation: @escaping @Sendable () -> Void) {}

            func update() {
                var value = 0
                accept {
                    value += 1
                }
            }
            """,
            otherArguments: [
                "-swift-version", "5", "-strict-concurrency=complete", "-parse-as-library"
            ],
            includeSDK: false
        )
        defer { fixture.cleanup() }

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["data-race"]
        )

        let finding = try XCTUnwrap(manifest.findings.first)
        XCTAssertEqual(manifest.findings.count, 1)
        XCTAssertEqual(finding.ruleId, "data-race")
        XCTAssertEqual(finding.diagnosticId, "concurrent_access_of_local_capture")
        XCTAssertEqual(finding.line, 6)
        XCTAssertEqual(finding.matchedConstruct, "value += 1")
    }
}

final class SwiftPMSharedMutableStateTests: XCTestCase {
    func testClassifiesSharedMutableStateByDeclarationScope() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        var globalCounter = 0
        struct State {
            static var counter = 0
        }
        """)
        defer { fixture.cleanup() }
        let diagnostics = fixture.sourceURL.path +
            ":1:5: warning: global shared state [shared_mutable_state_decl] [#SharedMutableState]\n" +
            fixture.sourceURL.path +
            ":3:16: warning: static shared state [shared_mutable_state_decl] [#SharedMutableState]\n"

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["global-state", "mutable-static"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data(diagnostics.utf8))
            }
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["global-state", "mutable-static"])
        XCTAssertEqual(manifest.findings.map(\.ruleId), ["global-state", "mutable-static"])
        XCTAssertEqual(
            manifest.findings.map { $0.supportingContext["compilerDeclarationScope"] },
            ["file", "type"]
        )
        XCTAssertTrue(manifest.findings.allSatisfy {
            $0.diagnosticId == "shared_mutable_state_decl" &&
                $0.supportingContext["swiftassistDiagnosticClassifier"] ==
                "swift-syntax-declaration-scope"
        })
    }

    func testSharedMutableStateDoesNotLeakAcrossRequestedRuleScope() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        struct State {
            static var counter = 0
        }
        """)
        defer { fixture.cleanup() }
        let diagnostic = fixture.sourceURL.path +
            ":2:16: warning: static shared state [shared_mutable_state_decl] [#SharedMutableState]\n"

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["global-state"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data(diagnostic.utf8))
            }
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["global-state"])
        XCTAssertTrue(manifest.findings.isEmpty)
    }

    func testUnclassifiableSharedMutableStateRefusesCoverage() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        func update() {
            var local = 0
            local += 1
        }
        """)
        defer { fixture.cleanup() }
        let diagnostic = fixture.sourceURL.path +
            ":2:9: warning: local state [shared_mutable_state_decl] [#SharedMutableState]\n"

        XCTAssertThrowsError(try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["global-state", "mutable-static"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data(diagnostic.utf8))
            }
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.invalidDiagnosticStream(
                module: "App",
                detail: let detail
            ) = error else {
                return XCTFail("Expected invalidDiagnosticStream, got \(error)")
            }
            XCTAssertTrue(detail.contains("does not identify a supported variable binding"))
        }
    }
}

final class SwiftPMCompilerDiagnosticPolicyTests: XCTestCase {
    func testCombinedModuleAndSILRulesUseDistinctCompleteInvocations() throws {
        let fixture = try DiagnosticCaptureFixture()
        defer { fixture.cleanup() }

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["deprecated-api", "exclusive-access"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                let emitsModule = arguments.contains("-emit-module")
                let emitsSIL = arguments.contains("-emit-sil")
                XCTAssertNotEqual(emitsModule, emitsSIL)
                XCTAssertFalse(arguments.contains("-typecheck"))
                return .init(status: 0, output: Data())
            }
        )

        XCTAssertEqual(manifest.invocations.count, 2)
        XCTAssertEqual(
            Set(manifest.invocations.map(\.id)),
            [
                "C.App-debug.module.swiftassist-module",
                "C.App-debug.module.swiftassist-sil",
            ]
        )
        let coverage = Dictionary(uniqueKeysWithValues: manifest.coverage.map {
            ($0.ruleId, $0.invocationIds)
        })
        XCTAssertEqual(coverage["deprecated-api"]?.count, 1)
        XCTAssertEqual(coverage["exclusive-access"]?.count, 1)
        XCTAssertNotEqual(
            coverage["deprecated-api"]?.first,
            coverage["exclusive-access"]?.first
        )
    }

    func testFailedTypecheckRefusesCompleteCoverage() throws {
        let fixture = try DiagnosticCaptureFixture()
        defer { fixture.cleanup() }

        XCTAssertThrowsError(try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["deprecated-api"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 1, output: Data("typecheck failed\n".utf8))
            }
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.compilerFailed(
                module: "App",
                status: 1,
                diagnostics: let diagnostics
            ) = error else {
                return XCTFail("Expected compilerFailed, got \(error)")
            }
            XCTAssertEqual(diagnostics, "typecheck failed\n")
        }
    }

    func testExclusiveAccessCoverageUsesSILEmission() throws {
        let fixture = try DiagnosticCaptureFixture()
        defer { fixture.cleanup() }

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["exclusive-access"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                XCTAssertTrue(arguments.contains("-emit-sil"))
                XCTAssertTrue(arguments.contains("-whole-module-optimization"))
                XCTAssertTrue(arguments.contains("-o"))
                XCTAssertFalse(arguments.contains("-typecheck"))
                return .init(status: 0, output: Data())
            }
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["exclusive-access"])
        XCTAssertTrue(manifest.findings.isEmpty)
    }

    func testRealCompilerEmitsExclusiveAccessNegativeCoverage() throws {
        let fixture = try DiagnosticCaptureFixture(
            source: """
            func useTwo(_ first: inout Int, _ second: inout Int) {}
            func valid() {
                var first = 0
                var second = 0
                useTwo(&first, &second)
            }
            """,
            companionSource: "struct Companion {}\n",
            includeSDK: false
        )
        defer { fixture.cleanup() }

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["exclusive-access"]
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["exclusive-access"])
        XCTAssertEqual(manifest.invocations.first?.sources.count, 2)
        XCTAssertTrue(manifest.findings.isEmpty)
    }

    func testRealCompilerCapturesImplementationOnlyLibraryEvolutionWarning() throws {
        let fixture = try DiagnosticCaptureFixture(
            source: """
            @_implementationOnly import Foundation
            public func value() -> Int { 1 }
            """,
            includeSDK: false
        )
        defer { fixture.cleanup() }

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["deprecated-api"]
        )

        XCTAssertEqual(manifest.findings.map(\.ruleId), ["deprecated-api"])
        XCTAssertEqual(
            manifest.findings.map(\.diagnosticId),
            ["implementation_only_requires_library_evolution"]
        )
    }

    func testExclusiveAccessCompilerFailureRefusesNegativeCoverage() throws {
        let fixture = try DiagnosticCaptureFixture(
            source: """
            func useTwo(_ first: inout Int, _ second: inout Int) {}
            func invalid() {
                var value = 0
                useTwo(&value, &value)
            }
            """,
            includeSDK: false
        )
        defer { fixture.cleanup() }

        XCTAssertThrowsError(try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["exclusive-access"]
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.compilerFailed(
                module: "App",
                status: 1,
                diagnostics: let diagnostics
            ) = error else {
                return XCTFail("Expected compilerFailed, got \(error)")
            }
            XCTAssertTrue(diagnostics.contains("[inout_argument_alias]"), diagnostics)
            XCTAssertTrue(diagnostics.contains("[exclusivity_access_required]"), diagnostics)
        }
    }

    func testDataRaceCoverageRefusesIncompleteSwiftFiveConcurrencyMode() throws {
        let fixture = try DiagnosticCaptureFixture(otherArguments: [
            "-swift-version", "5", "-strict-concurrency=targeted", "-parse-as-library"
        ])
        defer { fixture.cleanup() }

        XCTAssertThrowsError(try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["data-race"],
            runner: { _, _, _, _ in
                XCTFail("Incomplete concurrency metadata must fail before launching the compiler")
                return .init(status: 0, output: Data())
            }
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.incompleteDiagnosticConfiguration(
                module: "App",
                rules: ["data-race"]
            ) = error else {
                return XCTFail("Expected incompleteDiagnosticConfiguration, got \(error)")
            }
        }
    }

    func testNonSendableCoverageRefusesIncompleteSwiftFiveConcurrencyMode() throws {
        let fixture = try DiagnosticCaptureFixture(otherArguments: [
            "-swift-version", "5", "-strict-concurrency=targeted", "-parse-as-library"
        ])
        defer { fixture.cleanup() }

        XCTAssertThrowsError(try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["non-sendable-capture"],
            runner: { _, _, _, _ in
                XCTFail("Incomplete concurrency metadata must fail before launching the compiler")
                return .init(status: 0, output: Data())
            }
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.incompleteDiagnosticConfiguration(
                module: "App",
                rules: ["non-sendable-capture"]
            ) = error else {
                return XCTFail("Expected incompleteDiagnosticConfiguration, got \(error)")
            }
        }
    }

    func testSharedMutableStateCoverageRefusesIncompleteSwiftFiveConcurrencyMode() throws {
        let fixture = try DiagnosticCaptureFixture(otherArguments: [
            "-swift-version", "5", "-strict-concurrency=targeted", "-parse-as-library"
        ])
        defer { fixture.cleanup() }

        XCTAssertThrowsError(try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["global-state", "mutable-static"],
            runner: { _, _, _, _ in
                XCTFail("Incomplete concurrency metadata must fail before launching the compiler")
                return .init(status: 0, output: Data())
            }
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.incompleteDiagnosticConfiguration(
                module: "App",
                rules: ["global-state", "mutable-static"]
            ) = error else {
                return XCTFail("Expected incompleteDiagnosticConfiguration, got \(error)")
            }
        }
    }

    func testMainThreadUICoverageRequiresCompleteConcurrencyAndAnSDK() throws {
        do {
            let fixture = try DiagnosticCaptureFixture(
                otherArguments: ["-swift-version", "5", "-strict-concurrency=targeted"]
            )
            defer { fixture.cleanup() }

            XCTAssertThrowsError(try captureMainThreadUI(fixture)) { error in
                guard case SwiftPMCompilerDiagnosticCaptureError.incompleteDiagnosticConfiguration(
                    module: "App",
                    rules: ["main-thread-ui"]
                ) = error else {
                    return XCTFail("Expected incompleteDiagnosticConfiguration, got \(error)")
                }
            }
        }

        let fixture = try DiagnosticCaptureFixture(includeSDK: false)
        defer { fixture.cleanup() }
        XCTAssertThrowsError(try captureMainThreadUI(fixture)) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.unsafeSDK(
                module: "App",
                path: nil
            ) = error else {
                return XCTFail("Expected unsafeSDK, got \(error)")
            }
        }
    }

    private func captureMainThreadUI(
        _ fixture: DiagnosticCaptureFixture
    ) throws -> CompilerEvidenceManifest {
        try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["main-thread-ui"],
            runner: { _, _, _, _ in
                XCTFail("Invalid capture metadata must fail before launching the compiler")
                return .init(status: 0, output: Data())
            }
        )
    }

    func testCompleteSwiftFiveConcurrencyModeCapturesWarningsWithoutBuildWarningPolicy() throws {
        let fixture = try DiagnosticCaptureFixture(otherArguments: [
            "-swift-version", "5",
            "-strict-concurrency=complete",
            "-suppress-warnings",
            "-Xfrontend", "-warnings-as-errors",
            "-parse-as-library"
        ])
        defer { fixture.cleanup() }
        let diagnostic = fixture.sourceURL.path +
            ":2:1: warning: capture is not Sendable " +
            "[non_sendable_capture] [#SendableClosureCaptures]\n"

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["non-sendable-capture"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                XCTAssertFalse(arguments.contains("-suppress-warnings"))
                XCTAssertFalse(arguments.contains("-warnings-as-errors"))
                XCTAssertFalse(arguments.contains("-color-diagnostics"))
                XCTAssertTrue(arguments.contains("-no-warnings-as-errors"))
                XCTAssertTrue(arguments.contains("-no-color-diagnostics"))
                for index in arguments.indices where arguments[index] == "-Xfrontend" {
                    XCTAssertNotEqual(
                        arguments.indices.contains(index + 1) ? arguments[index + 1] : nil,
                        "-warnings-as-errors"
                    )
                }
                return .init(status: 0, output: Data(diagnostic.utf8))
            }
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["non-sendable-capture"])
        XCTAssertEqual(manifest.findings.map(\.diagnosticId), ["non_sendable_capture"])
    }

    func testWarnConcurrencyEnablesCompleteSwiftFiveCapture() throws {
        let fixture = try DiagnosticCaptureFixture(otherArguments: [
            "-swift-version", "5", "-warn-concurrency", "-parse-as-library"
        ])
        defer { fixture.cleanup() }

        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: ["non-sendable-capture"],
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data())
            }
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["non-sendable-capture"])
    }
}

struct DiagnosticCaptureFixture {
    let root: URL
    let sourceURL: URL
    let sourceFile: SourceFile
    let buildPath: URL
    let sdkURL: URL

    init(
        source: String = "@available(*, deprecated) func old() {}\nold()\n",
        companionSource: String? = nil,
        otherArguments: [String] = ["-swift-version", "6", "-parse-as-library"],
        includeSDK: Bool = true
    ) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "swiftassist-diagnostic-exporter-\(UUID().uuidString)",
            isDirectory: true
        )
        sourceURL = root.appendingPathComponent("Sources/App.swift")
        buildPath = root.appendingPathComponent("build")
        sdkURL = root.appendingPathComponent("SDK", isDirectory: true)
        let descriptionURL = buildPath.appendingPathComponent("debug/description.json")
        try FileManager.default.createDirectory(
            at: descriptionURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: sourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: sdkURL, withIntermediateDirectories: true)
        try source.write(
            to: sourceURL,
            atomically: true,
            encoding: .utf8
        )
        var sourcePaths = [sourceURL.path]
        if let companionSource {
            let companionURL = sourceURL.deletingLastPathComponent()
                .appendingPathComponent("Companion.swift")
            try companionSource.write(
                to: companionURL,
                atomically: true,
                encoding: .utf8
            )
            sourcePaths.append(companionURL.path)
        }
        sourceFile = try SourceFile(url: sourceURL)
        let description: [String: Any] = [
            "swiftCommands": [
                "C.App-debug.module": [
                    "executable": "/usr/bin/swiftc",
                    "moduleName": "App",
                    "otherArguments": includeSDK
                        ? otherArguments + ["-sdk", sdkURL.path]
                        : otherArguments,
                    "sources": sourcePaths
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: description)
            .write(to: descriptionURL, options: .atomic)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
