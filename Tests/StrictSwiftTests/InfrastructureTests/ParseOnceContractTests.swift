import Foundation
import XCTest

final class ParseOnceContractTests: XCTestCase {
    func testOnlyApprovedCoreEntrypointsParseSourceText() throws {
        let root = try repositoryRoot()
        let coreRoot = root.appendingPathComponent("Sources/StrictSwiftCore")
        let approved = Set([
            "AST/SourceFile.swift",
            // Recomposition parses Package.swift, not an analyzed source file.
            "Cohesion/RecompositionTopology.swift",
            // Verification parses newly rendered shadow-workspace output.
            "Cohesion/RecompositionVerificationWorkspace.swift",
            // Transformation verification parses newly rendered candidate output.
            "Transformation/TransformationEngine.swift",
            // Syntax recipe support validates newly synthesized declarations.
            "Transformation/Recipes/SyntaxRecipeSupport.swift",
            // Mutation challenge parses newly rendered source in a disposable shadow.
            "Review/TestChallengeEngine.swift",
            "Infrastructure/FixApplier.swift",
            "Infrastructure/SuppressionParser.swift",
        ])
        let enumerator = try XCTUnwrap(
            FileManager.default.enumerator(
                at: coreRoot,
                includingPropertiesForKeys: nil
            )
        )
        var unapproved: [String] = []

        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains("Parser.parse(source:") else { continue }
            let relative = file.path.replacingOccurrences(
                of: coreRoot.path + "/",
                with: ""
            )
            if !approved.contains(relative) {
                unapproved.append(relative)
            }
        }

        XCTAssertEqual(
            unapproved.sorted(),
            [],
            "SourceFile owns the canonical syntax tree; add only genuinely new-source parsing to the allowlist."
        )
    }

    private func repositoryRoot() throws -> URL {
        var candidate = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let fileManager = FileManager.default
        while candidate.path != "/" {
            if fileManager.fileExists(
                atPath: candidate.appendingPathComponent("Package.swift").path
            ) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }
}
