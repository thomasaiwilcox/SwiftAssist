import XCTest
import SwiftParser
@testable import SwiftAssistCore

extension TransformationEngineTests {
    func testTestDoubleRecipeGeneratesManagedActorIntoTestsOnly() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public protocol Loader: Sendable {
                func load(id: Int) async throws -> String
                func reset() async
            }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Loader.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: loader-double
            recipe: derive-test-double@1
            target: { symbol: Loader }
            testDouble: { name: LoaderTestDouble }
            output: Tests/AppTests/Generated/LoaderTestDouble.swift
            ownership: managed
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/loader-double/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.changeContract, .managedGeneration)
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        let generated = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(generated.contains("public actor LoaderTestDouble: Loader"))
        XCTAssertTrue(generated.contains("invocationCounts"))
        XCTAssertTrue(generated.contains("try await loadHandler(id)"))
    }

    func testTestDoubleRejectsProtocolShapesItCannotReproduceExactly() async throws {
        let protocolSources = [
            "protocol Loader { func load() async }",
            "public protocol Parent { func inherited() async }\npublic protocol Loader: Parent { func load() async }",
            "public protocol Loader { init(); func load() async }",
            "public protocol Loader { static func load() async }",
            "public protocol Loader { func load() async throws(any Error) }",
            "public protocol Loader { func load() async -> Self }",
            "public protocol Loader { func load(value _: Int) async }",
        ]
        for (index, source) in protocolSources.enumerated() {
            let root = try temporaryProject()
            defer { try? FileManager.default.removeItem(at: root) }
            try write(
                source + "\n",
                to: root.appendingPathComponent("Sources/App/Loader.swift")
            )
            let intentURL = root.appendingPathComponent("intent.yml")
            try write(
                """
                schema: 1
                format: swiftassist-transformation-intent
                id: unsupported-loader-\(index)
                recipe: derive-test-double@1
                target: { symbol: Loader }
                testDouble: { name: LoaderDouble }
                output: Tests/AppTests/Generated/LoaderDouble.swift
                ownership: managed
                """,
                to: intentURL
            )

            let (plan, _) = try await TransformationEngine().plan(
                intentURL: intentURL,
                projectRoot: root,
                outputPlanURL: root.appendingPathComponent("plan.json")
            )
            XCTAssertEqual(plan.assessment, .blocked, "shape \(index)")
            XCTAssertTrue(plan.operations.isEmpty, "shape \(index)")
            XCTAssertFalse(plan.blockers.isEmpty, "shape \(index)")
        }
    }

    func testEnumRecipeRequestsDecisionInsteadOfGuessingSwitchPolicy() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            enum Status { case active }
            func label(_ status: Status) -> String {
                switch status { case .active: "Active" }
            }
            """,
            to: root.appendingPathComponent("Sources/App/Status.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: status-archived
            recipe: add-enum-case@1
            target: { symbol: Status }
            enumCase: { name: archived }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/status-archived/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .decisionsRequired)
        XCTAssertEqual(plan.decisions.map(\.id), ["unproven-switch-completeness"])
        XCTAssertTrue(plan.operations.isEmpty)
    }

    func testEnumRecipeBindsExistingCaseToExactTargetAndAssociatedValueShape() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Status.swift")
        try write(
            """
            enum Status { case active }
            enum OtherStatus { case archived(value: Int) }
            """ + "\n",
            to: sourceURL
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: status-archived
            recipe: add-enum-case@1
            target: { symbol: Status }
            enumCase:
              name: archived
              associatedValues: ['value: Int']
            switchPolicy: { unprovenCompleteness: review }
            ownership: in-place
            """,
            to: intentURL
        )

        let planURL = root.appendingPathComponent(".swiftassist/runs/status-archived/plan.json")
        let (addition, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(addition.assessment, .review)
        let hash = try XCTUnwrap(addition.operations.first?.blobSHA256)
        let content = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(content.contains("case archived(value: Int)"))

        try write(
            """
            enum Status { case active; case archived(String) }
            enum OtherStatus { case archived(value: Int) }
            """ + "\n",
            to: sourceURL
        )
        let (mismatch, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("mismatch-plan.json")
        )
        XCTAssertEqual(mismatch.assessment, .blocked)
        XCTAssertTrue(mismatch.operations.isEmpty)
        XCTAssertTrue(mismatch.blockers.contains { $0.contains("associated-value shape") })

        try write(
            """
            enum Status { case active; case archived(value: Int) }
            enum OtherStatus { case archived(value: Int) }
            """ + "\n",
            to: sourceURL
        )
        let (satisfied, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("satisfied-plan.json")
        )
        XCTAssertEqual(satisfied.assessment, .automatic)
        XCTAssertTrue(satisfied.operations.isEmpty)
    }

    func testEnumRecipeRejectsAssociatedValueSourceShapeInjection() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "enum Status { case active }\n",
            to: root.appendingPathComponent("Sources/App/Status.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: escaped-enum-case
            recipe: add-enum-case@1
            target: { symbol: Status }
            enumCase:
              name: archived
              associatedValues:
                - |
                  Int)
                  case injected
            switchPolicy: { unprovenCompleteness: review }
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
            XCTFail("Expected declaration-shape validation to reject associated-value injection")
        } catch let error as TransformationError {
            guard case .invalidIntent(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("exactly one Swift enum-case declaration"))
        }
    }


    func testStateMachineRecipeValidatesReachabilityAndGeneratesDecisionTable() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Anchor {}\n", to: root.appendingPathComponent("Sources/App/Anchor.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: sync-machine
            recipe: state-machine@1
            stateMachine: { name: SyncMachine, initial: idle }
            states: [idle, running, complete]
            events: [start, finish, reset]
            transitions:
              - { from: idle, event: start, to: running }
              - { from: running, event: finish, to: complete }
              - { from: complete, event: reset, to: idle }
            output: Sources/Generated/SwiftAssist/SyncMachine.swift
            ownership: managed
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/sync-machine/plan.json")
        let (plan, _) = try await TransformationEngine().plan(intentURL: intentURL, projectRoot: root, outputPlanURL: planURL)
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.count, 1)
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        let content = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(content.contains("case (.idle, .start):"))
        XCTAssertTrue(content.contains("throw InvalidTransition"))
        XCTAssertFalse(Parser.parse(source: content).hasError)
    }

    func testBuiltInRecipeSchemasRejectUnknownIntentKeys() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Task {}\n", to: root.appendingPathComponent("Sources/App/Task.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: strict-property
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '""' }
            unknownChoice: silently-ignored-before-strict-schemas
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
            XCTFail("Expected unknown intent key rejection")
        } catch let error as TransformationError {
            guard case .invalidIntent(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("unknown intent key"))
        }
    }

    func testStoredPropertyRequiresExactExistingDeclarationForSatisfaction() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write("struct Task { var title: Int = 0 }\n", to: sourceURL)
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: exact-property
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '""' }
            ownership: in-place
            """,
            to: intentURL
        )
        let (blocked, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("blocked/plan.json")
        )
        XCTAssertEqual(blocked.assessment, .blocked)
        XCTAssertTrue(blocked.operations.isEmpty)
        XCTAssertTrue(blocked.blockers.contains { $0.contains("does not exactly match") })

        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: exact-property
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: Int, default: "0" }
            ownership: in-place
            """,
            to: intentURL
        )
        let (satisfied, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("satisfied/plan.json")
        )
        XCTAssertEqual(satisfied.assessment, .automatic)
        XCTAssertTrue(satisfied.operations.isEmpty)
    }

    func testTestDoubleRejectsOverloadedRequirementNames() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public protocol Loader: Sendable {
                func load(id: Int) async -> String
                func load(name: String) async -> String
            }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Loader.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: overloaded-loader
            recipe: derive-test-double@1
            target: { symbol: Loader }
            testDouble: { name: LoaderDouble }
            output: Tests/AppTests/Generated/LoaderDouble.swift
            ownership: managed
            """,
            to: intentURL
        )
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("plan.json")
        )
        XCTAssertEqual(plan.assessment, .blocked)
        XCTAssertTrue(plan.operations.isEmpty)
        XCTAssertTrue(plan.blockers.contains { $0.contains("unique function names") })
    }

    func testManagedRepositoryDetectsExactDriftAndSourceRoleViolations() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("public struct Item: Sendable {}\n", to: root.appendingPathComponent("Sources/App/Item.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: item-repository
            recipe: actor-backed-repository@1
            repository: { name: ItemRepository, entity: Item, identifier: Int }
            output: Sources/App/ItemRepository.swift
            ownership: managed
            """,
            to: intentURL
        )
        let firstPlanURL = root.appendingPathComponent("first/plan.json")
        let (first, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: firstPlanURL
        )
        let blob = try XCTUnwrap(first.operations.first?.blobSHA256)
        let generated = try String(
            contentsOf: firstPlanURL.deletingLastPathComponent().appendingPathComponent("blobs/\(blob)"),
            encoding: .utf8
        )
        try write(generated + "// manual drift\n", to: root.appendingPathComponent("Sources/App/ItemRepository.swift"))

        let (drift, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("drift/plan.json")
        )
        XCTAssertEqual(drift.operations.map(\.kind), [.replace])
        XCTAssertEqual(drift.approvals.map(\.id), ["managed-repository-regeneration"])

        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: invalid-test-repository
            recipe: actor-backed-repository@1
            repository: { name: TestRepository, entity: Item, identifier: Int }
            output: Tests/AppTests/TestRepository.swift
            ownership: managed
            """,
            to: intentURL
        )
        let (roleBlocked, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("role/plan.json")
        )
        XCTAssertEqual(roleBlocked.assessment, .blocked)
        XCTAssertTrue(roleBlocked.operations.isEmpty)
        XCTAssertTrue(roleBlocked.blockers.contains { $0.contains("source role 'test'") })
    }

    func testGeneratedTransformationReferenceMatchesExecutableRegistry() throws {
        let reference = try String(
            contentsOf: repositoryRoot()
                .appendingPathComponent("Documentation/TransformationReference.generated.md"),
            encoding: .utf8
        )
        XCTAssertEqual(reference, TransformationRegistry.builtIn.markdownReference)
    }

}
