import XCTest
@testable import SwiftAssistCore

extension TransformationEngineTests {
    func testIntentRejectsIdentifiersThatCouldEscapeThePlanBundle() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: ../../outside
            recipe: add-stored-property@1
            """,
            to: intentURL
        )

        XCTAssertThrowsError(try TransformationIntent.load(from: intentURL)) { error in
            guard case TransformationError.invalidIntent = error else {
                return XCTFail("Expected invalid intent, got \(error)")
            }
        }
    }

    func testBoundedReportPreflightsBudgetBeforeWritingContinuationArtifact() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = BoundedReportWriter()
        let small = try writer.render(
            ["payload": "ok"], budgetBytes: 256, projectRoot: root
        )
        XCTAssertLessThanOrEqual(small.utf8.count, 256)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(".swiftassist").path
            )
        )

        let value = ["payload": String(repeating: "x", count: 8_000)]
        var requiredBudget = 0
        XCTAssertThrowsError(
            try writer.render(value, budgetBytes: 256, projectRoot: root)
        ) { error in
            guard case let WorkspaceError.insufficientArtifactReferenceBudget(actual, minimum) = error else {
                return XCTFail("Expected continuation budget error, got \(error)")
            }
            XCTAssertEqual(actual, 256)
            XCTAssertGreaterThan(minimum, actual)
            requiredBudget = minimum
        }
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(".swiftassist").path
            ),
            "A rejected report must not leave an artifact behind"
        )

        let rendered = try writer.render(
            value, budgetBytes: requiredBudget, projectRoot: root
        )
        XCTAssertEqual(rendered.utf8.count, requiredBudget)
        let report = try JSONDecoder().decode(
            BoundedArtifactReport.self,
            from: Data(rendered.utf8)
        )
        XCTAssertTrue(report.truncated)
        XCTAssertEqual(report.artifact.sha256.count, 64)
        let artifact = root.appendingPathComponent(report.artifact.path)
        let data = try Data(contentsOf: artifact)
        XCTAssertEqual(data.count, report.artifact.byteCount)
        XCTAssertEqual(SHA256Digest.hexDigest(data), report.artifact.sha256)
    }

    func testRegistryIsVersionedDeterministicAndComplete() throws {
        let registry = TransformationRegistry.builtIn
        XCTAssertFalse(registry.descriptors.isEmpty)
        XCTAssertEqual(
            Set(registry.descriptors.map(\.versionedID)).count,
            registry.descriptors.count
        )
        XCTAssertEqual(registry.fingerprint.count, 64)
        XCTAssertNotNil(registry.descriptor(for: "derive-test-double@1"))
        XCTAssertNotNil(registry.descriptor(for: "strictswift-recompose@1"))
        XCTAssertNotNil(registry.descriptor(for: "propagate-dependency@1"))
        XCTAssertNotNil(registry.descriptor(for: "add-navigation-destination@1"))
        XCTAssertNotNil(registry.descriptor(for: "migrate-callback-to-async@1"))
    }

    func testPublicRegistryAcceptsCustomRecipesAndRejectsDuplicates() throws {
        let recipe = FixtureTransformationRecipe()
        let registry = try TransformationRegistry(recipes: [recipe])
        XCTAssertEqual(registry.descriptors.map(\.versionedID), ["fixture-recipe@1"])
        XCTAssertThrowsError(try TransformationRegistry(recipes: [recipe, recipe]))
        XCTAssertEqual(
            try TransformationRegistry.builtIn.adding([recipe]).descriptors.count,
            TransformationRegistry.builtIn.descriptors.count + 1
        )
    }

    func testSchemaOnePlanRemainsReadableWithoutEmbeddedVerificationContract() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = transactionFixturePlan(root: root, operations: [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(plan)) as? [String: Any]
        )
        object["schema"] = 1
        object.removeValue(forKey: "verificationContract")
        let planURL = root.appendingPathComponent("plan-v1.json")
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            .write(to: planURL)

        let decoded = try TransformationEngine.readPlan(from: planURL)
        XCTAssertEqual(decoded.schema, 1)
        XCTAssertNil(decoded.verificationContract)
        XCTAssertNoThrow(try decoded.validateContract())
    }

    func testPlanRejectsNonCanonicalBlobIdentitiesBeforeResolvingPaths() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let operation = TransformationOperation(
            id: "unsafe-blob",
            kind: .create,
            path: "Sources/Item.swift",
            expectedSHA256: nil,
            outputSHA256: "../../outside",
            blobSHA256: "../../outside",
            affectedSymbols: ["Item"]
        )
        let plan = transactionFixturePlan(root: root, operations: [operation])

        XCTAssertThrowsError(try plan.validateContract()) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .invalidPlan("operation 'unsafe-blob' contains a non-canonical SHA-256 digest")
            )
        }
    }

    func testEquivalentContractRejectsChangedDeclarationSurface() async throws {
        let beforeRoot = try temporaryProject(withPackage: false)
        let afterRoot = try temporaryProject(withPackage: false)
        defer {
            try? FileManager.default.removeItem(at: beforeRoot)
            try? FileManager.default.removeItem(at: afterRoot)
        }
        try write("public struct Item { public let id: Int }\n", to: beforeRoot.appendingPathComponent("Sources/Item.swift"))
        try write("public struct Item { public let name: String }\n", to: afterRoot.appendingPathComponent("Sources/Item.swift"))
        let before = try await WorkspaceLoader().load(projectRoot: beforeRoot)
        let after = try await WorkspaceLoader().load(projectRoot: afterRoot)
        let descriptor = FixtureTransformationRecipe().descriptor
        let result = ChangeContractVerifier.verify(
            plan: transactionFixturePlan(root: beforeRoot, operations: []),
            descriptor: descriptor,
            before: before,
            after: after,
            policy: TransformationPolicy(
                verification: TransformationVerificationPolicy(
                    build: false,
                    test: false,
                    strictSwiftCheck: false
                )
            )
        )

        XCTAssertTrue(result.failed)
        XCTAssertEqual(
            result.checks.first(where: { $0.name == "declaration-preservation" })?.status,
            .failed
        )
        XCTAssertEqual(
            result.checks.first(where: { $0.name == "public-api-equivalence" })?.status,
            .failed
        )
    }

    func testStoredPropertyPlanUsesBlobsAndAppliesAtomically() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write(
            """
            public struct Task {
                public let id: Int
            }
            """ + "\n",
            to: sourceURL
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: task-environment
            recipe: add-stored-property@1
            target:
              symbol: Task
            property:
              name: environment
              type: String?
              default: nil
              access: public
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/task-environment/plan.json")
        let (plan, summary) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.count, 1)
        XCTAssertEqual(plan.operations[0].blobSHA256, plan.operations[0].outputSHA256)
        XCTAssertFalse(String(decoding: try Data(contentsOf: planURL), as: UTF8.self).contains("newContent"))
        XCTAssertEqual(summary.operationCount, 1)
        let blobURL = planURL.deletingLastPathComponent()
            .appendingPathComponent("blobs/\(try XCTUnwrap(plan.operations[0].blobSHA256))")
        XCTAssertTrue(FileManager.default.fileExists(atPath: blobURL.path))

        let proof = try await TransformationEngine().verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: ["stored-property-policy"],
            approvalProvenance: ["stored-property-policy": "unit-test"]
        )
        let baselineLog = try? String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("logs/baseline-build.log"),
            encoding: .utf8
        )
        XCTAssertEqual(proof.status, .passed, "\(proof.checks)\n\(baselineLog ?? "no baseline log")")
        XCTAssertEqual(proof.appliedOperations.count, 1)
        XCTAssertTrue(try String(contentsOf: sourceURL, encoding: .utf8).contains("public var environment: String? = nil"))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(".swiftassist/transactions/active").path
            )
        )
    }

    func testVerificationCommandsCannotWriteToActiveWorkspace() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let escapedWrite = root.appendingPathComponent("verification-escaped.txt")
        try write(
            """
            // swift-tools-version:6.0
            import Foundation
            import PackageDescription

            _ = try? "escaped".write(
                toFile: "\(escapedWrite.path)",
                atomically: true,
                encoding: .utf8
            )

            let package = Package(
                name: "Fixture",
                targets: [
                    .target(name: "App"),
                    .testTarget(name: "AppTests", dependencies: ["App"]),
                ]
            )
            """,
            to: root.appendingPathComponent("Package.swift")
        )
        try write(
            "public struct Task { public let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/Task.swift")
        )
        try write(
            """
            schema: 1
            format: swiftassist-transformation-policy
            verification:
              build: true
              test: true
              strictSwiftCheck: false
              commandTimeoutSeconds: 120
            """,
            to: root.appendingPathComponent(".swiftassist/transform.yml")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: confined-verification
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: note, type: String?, default: nil, access: public }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/confined-verification/plan.json")
        _ = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: escapedWrite.path))

        let proof = try await TransformationEngine().verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: ["stored-property-policy"],
            approvalProvenance: ["stored-property-policy": "unit-test"]
        )

        XCTAssertEqual(proof.status, .passed, "\(proof.checks)")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: escapedWrite.path),
            "Verification commands must not write into the active workspace."
        )
    }

    func testStoredPropertyUsesExplicitRepresentationRegistryWithoutNameGuessing() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "struct Task { let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/Task.swift")
        )
        try write(
            "struct DatabaseRow { let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/DatabaseRow.swift")
        )
        try write(
            """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: task
                canonical: { module: App, symbol: Task }
                projections:
                  - { module: App, symbol: DatabaseRow, policy: lossless }
            """,
            to: root.appendingPathComponent(".swiftassist/representations.yml")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: represented-task
            recipe: add-stored-property@1
            target: { symbol: Task }
            property:
              name: title
              type: String
              default: '""'
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/represented-task/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(Set(plan.operations.flatMap(\.affectedSymbols)), [
            "Task", "Task.title", "DatabaseRow", "DatabaseRow.title",
        ])
        XCTAssertEqual(plan.operations.count, 2)
        XCTAssertEqual(plan.operations, plan.operations.sorted { $0.id < $1.id })
        XCTAssertNoThrow(try plan.validateContract())
        XCTAssertTrue(plan.warnings.contains { $0.contains("Representation family 'task'") })
        let contents = try plan.operations.map { operation in
            let hash = try XCTUnwrap(operation.blobSHA256)
            return try String(
                contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
                encoding: .utf8
            )
        }
        XCTAssertTrue(contents.allSatisfy {
            $0.components(separatedBy: "var title: String = \"\"").count - 1 == 1
        })
    }

    func testStoredPropertyDoesNotInferCanonicalFamilyFromProjectionTarget() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            struct Task { let id: Int }
            struct DatabaseRow { let id: Int }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Models.swift")
        )
        try write(
            """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: task
                canonical: { symbol: Task }
                projections:
                  - { symbol: DatabaseRow, policy: lossless }
            """,
            to: root.appendingPathComponent(".swiftassist/representations.yml")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: projection-only
            recipe: add-stored-property@1
            target: { symbol: DatabaseRow }
            property: { name: title, type: String, default: '\"\"' }
            ownership: in-place
            """,
            to: intentURL
        )

        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("plan.json")
        )

        XCTAssertEqual(plan.operations.flatMap(\.affectedSymbols), ["DatabaseRow", "DatabaseRow.title"])
        XCTAssertFalse(plan.warnings.contains { $0.contains("Representation family") })
    }

    func testStoredPropertyRejectsIntentStringsThatEscapeOneDeclaration() async throws {
        let maliciousPropertyBodies = [
            "  type: |\n    Int = 0\n    var injected: Int\n  default: \"0\"",
            "  type: Int\n  default: |\n    0\n    var injected: Int = 1",
        ]
        for (index, propertyBody) in maliciousPropertyBodies.enumerated() {
            let root = try temporaryProject()
            defer { try? FileManager.default.removeItem(at: root) }
            try write("struct Task {}\n", to: root.appendingPathComponent("Sources/App/Task.swift"))
            let intentURL = root.appendingPathComponent("intent.yml")
            try write(
                """
                schema: 1
                format: swiftassist-transformation-intent
                id: escaped-property-\(index)
                recipe: add-stored-property@1
                target: { symbol: Task }
                property:
                  name: value
                \(propertyBody)
                ownership: in-place
                """,
                to: intentURL
            )

            do {
                _ = try await TransformationEngine().plan(
                    intentURL: intentURL,
                    projectRoot: root,
                    outputPlanURL: root.appendingPathComponent("plan.json")
                )
                XCTFail("Expected declaration-shape validation to reject malicious field \(index)")
            } catch let error as TransformationError {
                guard case .invalidIntent(let detail) = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
                XCTAssertTrue(detail.contains("exactly one stored Swift property declaration"))
            }
        }
    }

    func testCodableEvolutionUsesSyntaxForMultilineDirectConformance() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public struct Task:
                Sendable,
                Codable
            {
                public var id: Int
            }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Task.swift")
        )
        let intentURL = try codableEvolutionIntent(in: root)
        let planURL = root.appendingPathComponent(".swiftassist/runs/codable-plan/plan.json")

        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )

        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.flatMap(\.affectedSymbols), ["Task", "Task.note"])
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        let content = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(content.contains("public var note: String?"))
    }

    func testCodableEvolutionRefusesCustomCodingAndSourceShapeInjection() async throws {
        let customRoot = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: customRoot) }
        try write(
            """
            struct Task: Codable {
                var id: Int
                enum CodingKeys: String, CodingKey { case id }
            }
            """ + "\n",
            to: customRoot.appendingPathComponent("Sources/App/Task.swift")
        )
        let customIntent = try codableEvolutionIntent(in: customRoot)
        let (customPlan, _) = try await TransformationEngine().plan(
            intentURL: customIntent,
            projectRoot: customRoot,
            outputPlanURL: customRoot.appendingPathComponent("custom-plan.json")
        )
        XCTAssertEqual(customPlan.assessment, .decisionsRequired)
        XCTAssertEqual(customPlan.decisions.map(\.id), ["coding-keys"])
        XCTAssertTrue(customPlan.operations.isEmpty)

        let injectionRoot = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: injectionRoot) }
        try write(
            "struct Task: Codable { var id: Int }\n",
            to: injectionRoot.appendingPathComponent("Sources/App/Task.swift")
        )
        let injectionIntent = try codableEvolutionIntent(
            in: injectionRoot,
            typeYAML: "|\n      String?\n      var injected: Int?"
        )
        do {
            _ = try await TransformationEngine().plan(
                intentURL: injectionIntent,
                projectRoot: injectionRoot,
                outputPlanURL: injectionRoot.appendingPathComponent("injection-plan.json")
            )
            XCTFail("Expected synthesized declaration shape validation to reject source injection")
        } catch let error as TransformationError {
            guard case .invalidIntent(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("exactly one stored Swift property declaration"))
        }
    }

    func testCodableEvolutionBindsPayloadShapesAndExactExistingDeclaration() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write(
            "struct Task: Codable { let id: Int; public let note: String? }\n",
            to: sourceURL
        )
        let intentURL = try codableEvolutionIntent(in: root)
        let (incompatible, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("incompatible-plan.json")
        )
        XCTAssertEqual(incompatible.assessment, .blocked)
        XCTAssertTrue(incompatible.blockers.contains { $0.contains("exact requested stored declaration") })

        try write(
            "struct Task: Codable { let id: Int; public var note: String? }\n",
            to: sourceURL
        )
        let (satisfied, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("satisfied-plan.json")
        )
        XCTAssertEqual(satisfied.assessment, .automatic)
        XCTAssertTrue(satisfied.operations.isEmpty)

        try write(
            "{\"id\":1,\"note\":\"already-new\"}\n",
            to: root.appendingPathComponent("Tests/AppTests/Fixtures/task-v1.json")
        )
        let (badHistory, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("bad-history-plan.json")
        )
        XCTAssertEqual(badHistory.assessment, .blocked)
        XCTAssertTrue(badHistory.blockers.contains { $0.contains("already contains new key") })
    }

    func testLossyRepresentationRequiresExplicitLossPolicy() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let registryURL = root.appendingPathComponent("representations.yml")
        try write(
            """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: task
                canonical: { symbol: Task }
                projections:
                  - { symbol: Summary, policy: lossy }
            """,
            to: registryURL
        )
        XCTAssertThrowsError(try RepresentationRegistry.load(from: registryURL))
    }

    func testStalePlanIsRejectedBeforePublication() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write("struct Task { let id: Int }\n", to: sourceURL)
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: stale-task
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '\"\"' }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/stale-task/plan.json")
        _ = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        try write("struct Task { let id: Int; let changed: Bool }\n", to: sourceURL)
        do {
            _ = try await TransformationEngine().verifyAndApply(
                planURL: planURL,
                projectRoot: root,
                approvals: ["stored-property-policy"],
                approvalProvenance: [:]
            )
            XCTFail("Expected stale workspace rejection")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .staleWorkspace)
        }
        XCTAssertFalse(try String(contentsOf: sourceURL, encoding: .utf8).contains("var title"))
    }

}
