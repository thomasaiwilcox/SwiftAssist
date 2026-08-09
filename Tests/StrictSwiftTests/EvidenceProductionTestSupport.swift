import Foundation
@testable import SwiftAssistCore

extension EvidenceProductionTests {
    var projectRuleIds: Set<String> {
        [
            "apple-build-configuration", "apple-bundle-resource",
            "apple-persistence-configuration", "apple-privacy-metadata",
            "apple-target-capability",
        ]
    }

    var compilerRuleIds: Set<String> {
        [
            "actor-isolation", "critical-section-await", "deprecated-api",
            "main-actor-blocking",
        ]
    }

    func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    struct ProjectProductionFixture {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("strictswift-project-producer-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("Sources"),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("Exports"),
                withIntermediateDirectories: true
            )
            try "import Foundation\n".write(
                to: root.appendingPathComponent("Sources/App.swift"),
                atomically: true,
                encoding: .utf8
            )
            let files: [String: String] = [
                "Exports/build-settings.json": #"{"SWIFT_VERSION":"6","SDKROOT":"iphoneos"}"#,
                "Exports/App.entitlements": Self.plist([
                    "<key>com.apple.security.app-sandbox</key><true/>",
                    "<key>com.apple.developer.icloud-container-identifiers</key><array><string>iCloud.example.App</string></array>",
                    "<key>com.apple.security.application-groups</key><array><string>group.example.shared</string></array>",
                ]),
                "Exports/Info.plist": Self.plist([
                    "<key>UIBackgroundModes</key><array><string>remote-notification</string></array>",
                    "<key>NSCameraUsageDescription</key><string>Take project photos</string>",
                    "<key>FixtureInteger</key><integer>1</integer>",
                ]),
                "Exports/PrivacyInfo.xcprivacy": Self.plist([
                    "<key>NSPrivacyAccessedAPITypes</key><array><dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryFileTimestamp</string><key>NSPrivacyAccessedAPITypeReasons</key><array><string>C617.1</string></array></dict></array>",
                ]),
                "Exports/resources.json": #"{"resources":["Localizable.xcstrings","Assets.xcassets","Assets.xcassets"]}"#,
                "Exports/persistence.json": #"{"cloudKitDatabase":"private","migrationOwner":"main-app"}"#,
                "Exports/project-description.json": #"{"target":"App"}"#,
            ]
            for (path, contents) in files {
                try contents.write(
                    to: root.appendingPathComponent(path),
                    atomically: true,
                    encoding: .utf8
                )
            }
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }

        private static func plist(_ body: [String]) -> String {
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>\(body.joined())</dict></plist>
            """
        }
    }

    struct CompilerProductionFixture {
        let root: URL
        let sourceURL: URL
        let argumentsURL: URL
        let diagnosticsURL: URL
        let invocation: CompilerEvidenceGenerationInvocation

        init(
            arguments: [String] = [
                "swiftc", "-typecheck", "Sources/App.swift", "-debug-diagnostic-names",
                "-diagnostic-style", "llvm", "-locale", "en",
            ],
            diagnostics: String = "Sources/App.swift:5:5: warning: 'oldAPI()' is deprecated: use currentAPI [availability_deprecated] [#DeprecatedDeclaration]\n",
            exitStatus: Int32 = 0
        ) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("strictswift-compiler-producer-\(UUID().uuidString)")
            sourceURL = root.appendingPathComponent("Sources/App.swift")
            argumentsURL = root.appendingPathComponent("Exports/arguments.json")
            diagnosticsURL = root.appendingPathComponent("Exports/diagnostics.txt")
            try FileManager.default.createDirectory(
                at: sourceURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: argumentsURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try """
            @available(*, deprecated, message: "use currentAPI")
            func oldAPI() {}

            func call() {
                oldAPI()
            }
            """.write(to: sourceURL, atomically: true, encoding: .utf8)
            try JSONSerialization.data(withJSONObject: arguments).write(to: argumentsURL)
            try diagnostics.write(to: diagnosticsURL, atomically: true, encoding: .utf8)
            invocation = CompilerEvidenceGenerationInvocation(
                id: "compile-app",
                moduleName: "App",
                compilerVersion: "Swift 6.3",
                arguments: "Exports/arguments.json",
                diagnostics: "Exports/diagnostics.txt",
                exitStatus: exitStatus,
                diagnosticsComplete: true,
                sources: ["Sources/App.swift"],
                coveredRuleIds: ["deprecated-api"]
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
