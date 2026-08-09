import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionFixture {
    let root: URL
    let sources: URL
    let configuration: Configuration

    init(
        verificationEnabled: Bool = true,
        recomposition: RecompositionConfiguration? = nil
    ) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "strictswift-recomposition-\(UUID().uuidString)",
            isDirectory: true
        )
        sources = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/Example"),
            withIntermediateDirectories: true
        )
        try """
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(
            name: "Fixture",
            targets: [.target(name: "Example")]
        )
        """.write(
            to: root.appendingPathComponent("Package.swift"),
            atomically: true,
            encoding: .utf8
        )
        configuration = Configuration(
            recomposition: recomposition ?? RecompositionConfiguration(
                verification: RecompositionVerificationConfiguration(
                    requireBuild: verificationEnabled,
                    requireTests: verificationEnabled,
                    requireAPIStability: verificationEnabled,
                    requireStrictSwift: verificationEnabled
                )
            )
        )
    }

    func writeFamily(owner: String, imports: [String]) throws {
        precondition(imports.count == 2)
        try write(
            "Sources/Example/\(owner).swift",
            "import \(imports[0])\n\nstruct \(owner) {}\n"
        )
        try write(
            "Sources/Example/\(owner)Actions.swift",
            "import \(imports[0])\n\nextension \(owner) { func action() {} }\n"
        )
        try write(
            "Sources/Example/\(owner)State.swift",
            "import \(imports[1])\n\nextension \(owner) { func state() {} }\n"
        )
    }

    func write(_ path: String, _ contents: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    func sourceFiles() throws -> [SourceFile] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Sources/Example"),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        let classification = SourceClassification(
            role: .production,
            targetName: "Example",
            source: .authoritativeTarget
        )
        return try urls.map {
            try SourceFile(
                url: $0,
                moduleName: "Example",
                classification: classification
            )
        }
    }

    func remove() {
        // best-effort: fixture teardown must not replace the test result
        try? FileManager.default.removeItem(at: root)
    }
}
