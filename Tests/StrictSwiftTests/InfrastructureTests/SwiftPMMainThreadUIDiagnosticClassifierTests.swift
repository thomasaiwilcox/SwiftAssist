import Foundation
@testable import SwiftAssistCore
import XCTest

final class SwiftPMMainThreadUIClassifierTests: XCTestCase {
    func testClassifiesAppKitPropertyMutationFromSDKDeclarationNote() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        func update(_ label: NSTextField) {
            label.stringValue = "updated"
        }
        """)
        defer { fixture.cleanup() }
        let diagnostics = actorIsolationDiagnostic(
            fixture: fixture,
            declarationPath: appKitDeclaration(in: fixture)
        )

        let manifest = try export(
            fixture: fixture,
            rules: ["main-thread-ui"],
            diagnostics: diagnostics
        )

        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["main-thread-ui"])
        XCTAssertEqual(manifest.findings.map(\.ruleId), ["main-thread-ui"])
        XCTAssertEqual(
            manifest.findings.first?.supportingContext["compilerDeclarationFramework"],
            "AppKit"
        )
        XCTAssertEqual(
            manifest.findings.first?.supportingContext["swiftassistDiagnosticClassifier"],
            "sdk-framework-declaration-note"
        )
    }

    func testPreservesGeneralActorFindingAndAddsUISpecialization() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        func update(_ label: NSTextField) {
            label.stringValue = "updated"
        }
        """)
        defer { fixture.cleanup() }

        let manifest = try export(
            fixture: fixture,
            rules: ["actor-isolation", "main-thread-ui"],
            diagnostics: actorIsolationDiagnostic(
                fixture: fixture,
                declarationPath: appKitDeclaration(in: fixture)
            )
        )

        XCTAssertEqual(manifest.findings.map(\.ruleId), ["actor-isolation", "main-thread-ui"])
    }

    func testProjectMainActorPropertyDoesNotBecomeUIFinding() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        @MainActor final class State { var value = 0 }
        func update(_ state: State) {
            state.value = 1
        }
        """)
        defer { fixture.cleanup() }
        let diagnostics = actorIsolationDiagnostic(
            fixture: fixture,
            line: 3,
            column: 11,
            declarationPath: fixture.sourceURL.path,
            declarationLine: 1,
            declarationColumn: 36
        )

        let manifest = try export(
            fixture: fixture,
            rules: ["main-thread-ui"],
            diagnostics: diagnostics
        )

        XCTAssertTrue(manifest.findings.isEmpty)
    }

    func testSameNamedFrameworkOutsideSelectedSDKIsNotTrusted() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        func update(_ label: Label) {
            label.text = "updated"
        }
        """)
        defer { fixture.cleanup() }
        let forged = fixture.root.appendingPathComponent(
            "Forged/AppKit.framework/Headers/Label.h"
        ).path

        let manifest = try export(
            fixture: fixture,
            rules: ["main-thread-ui"],
            diagnostics: actorIsolationDiagnostic(
                fixture: fixture,
                declarationPath: forged
            )
        )

        XCTAssertTrue(manifest.findings.isEmpty)
    }

    func testActorIsolationNoteWithoutStableIDRefusesUICoverage() throws {
        let fixture = try DiagnosticCaptureFixture(source: """
        func update(_ label: NSTextField) {
            label.stringValue = "updated"
        }
        """)
        defer { fixture.cleanup() }
        let diagnostics = fixture.sourceURL.path +
            ":2:11: warning: isolated [actor_isolated_non_self_reference]\n" +
            appKitDeclaration(in: fixture) +
            ":36:28: note: mutation is isolated\n"

        XCTAssertThrowsError(try export(
            fixture: fixture,
            rules: ["main-thread-ui"],
            diagnostics: diagnostics
        )) { error in
            guard case SwiftPMCompilerDiagnosticCaptureError.invalidDiagnosticStream(
                module: "App",
                detail: let detail
            ) = error else {
                return XCTFail("Expected invalidDiagnosticStream, got \(error)")
            }
            XCTAssertTrue(detail.contains("note lacks a stable diagnostic ID"))
        }
    }

    private func export(
        fixture: DiagnosticCaptureFixture,
        rules: Set<String>,
        diagnostics: String
    ) throws -> CompilerEvidenceManifest {
        try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildPath: fixture.buildPath,
            coveredRuleIds: rules,
            runner: { _, arguments, _, _ in
                if arguments == ["--version"] {
                    return .init(status: 0, output: Data("Swift version 6.3\n".utf8))
                }
                return .init(status: 0, output: Data(diagnostics.utf8))
            }
        )
    }

    private func actorIsolationDiagnostic(
        fixture: DiagnosticCaptureFixture,
        line: Int = 2,
        column: Int = 11,
        declarationPath: String,
        declarationLine: Int = 36,
        declarationColumn: Int = 28
    ) -> String {
        fixture.sourceURL.path +
            ":\(line):\(column): warning: isolated [actor_isolated_non_self_reference]\n" +
            declarationPath +
            ":\(declarationLine):\(declarationColumn): note: mutable " +
            "[actor_mutable_state]\n"
    }

    private func appKitDeclaration(in fixture: DiagnosticCaptureFixture) -> String {
        fixture.sdkURL.appendingPathComponent(
            "System/Library/Frameworks/AppKit.framework/Headers/NSControl.h"
        ).path
    }
}
