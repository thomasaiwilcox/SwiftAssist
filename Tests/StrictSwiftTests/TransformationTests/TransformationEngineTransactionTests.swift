import XCTest
@testable import SwiftAssistCore

extension TransformationEngineTests {
    func testRecipeRejectsEscapingOutputPath() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Item: Sendable {}\n", to: root.appendingPathComponent("Sources/App/Item.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: unsafe-repository
            recipe: actor-backed-repository@1
            repository: { name: ItemRepository, entity: Item, identifier: Int }
            output: ../Escaped.swift
            ownership: managed
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/unsafe/plan.json")
        do {
            _ = try await TransformationEngine().plan(
                intentURL: intentURL,
                projectRoot: root,
                outputPlanURL: planURL
            )
            XCTFail("Expected unsafe path rejection")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .unsafePath("../Escaped.swift"))
        }
    }

    func testAtomicTransactionRollsBackWhenPublicationFailsMidCampaign() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("not a directory", to: root.appendingPathComponent("Sources/blocker"))
        let planURL = root.appendingPathComponent("bundle/plan.json")
        let store = TransformationContentStore(planURL: planURL)
        try store.prepare()
        let firstHash = try store.writeBlob("struct First {}\n")
        let secondHash = try store.writeBlob("struct Second {}\n")
        let operations = [
            TransformationOperation(
                id: "first", kind: .create, path: "Sources/First.swift",
                expectedSHA256: nil, outputSHA256: firstHash,
                blobSHA256: firstHash, affectedSymbols: ["First"]
            ),
            TransformationOperation(
                id: "second", kind: .create, path: "Sources/blocker/Second.swift",
                expectedSHA256: nil, outputSHA256: secondHash,
                blobSHA256: secondHash, affectedSymbols: ["Second"]
            ),
        ]
        let plan = transactionFixturePlan(root: root, operations: operations)

        XCTAssertThrowsError(
            try AtomicWorkspaceTransaction.commit(
                plan: plan,
                contentStore: store,
                projectRoot: root
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/First.swift").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".swiftassist/transactions/active").path))
    }

    func testRecoveryRestoresHashBoundBackupFromInterruptedJournal() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/Value.swift")
        let original = Data("struct Value {}\n".utf8)
        try write(String(decoding: original, as: UTF8.self), to: source)
        try write("struct Value { let changed: Bool }\n", to: source)
        let journalRoot = try writeTransactionJournal(
            status: "publishing",
            entries: [[
                "operationID": "replace-value",
                "path": "Sources/Value.swift",
                "existed": true,
                "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "0.source",
                "permissions": 420,
            ]],
            backups: ["0.source": original],
            in: root
        )

        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryDistinguishesAbsentAndUnjournaledPreparation() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertFalse(try AtomicWorkspaceTransaction.recover(projectRoot: root))

        let active = root.appendingPathComponent(".swiftassist/transactions/active")
        try FileManager.default.createDirectory(
            at: active.appendingPathComponent("backups"),
            withIntermediateDirectories: true
        )
        XCTAssertTrue(try AtomicWorkspaceTransaction.recover(projectRoot: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: active.path))
    }

    func testRecoveryRejectsUnsafeBackupFilenameWithoutChangingDestination() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/Value.swift")
        let changed = "struct Value { let changed: Bool }\n"
        let original = Data("struct Value {}\n".utf8)
        try write(changed, to: source)
        let journalRoot = try writeTransactionJournal(
            status: "publishing",
            entries: [[
                "operationID": "replace-value",
                "path": "Sources/Value.swift",
                "existed": true,
                "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "../outside.source",
                "permissions": 420
            ]],
            in: root
        )
        try original.write(to: journalRoot.appendingPathComponent("outside.source"))

        XCTAssertThrowsError(try AtomicWorkspaceTransaction.recover(projectRoot: root)) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .transactionFailed(
                    "unsafe backup file '../outside.source' for 'Sources/Value.swift'"
                )
            )
        }
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), changed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryRejectsSymlinkedBackupWithoutChangingDestination() throws {
        let root = try temporaryProject()
        let outside = try temporaryProject()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        let source = root.appendingPathComponent("Sources/Value.swift")
        let changed = "struct Value { let changed: Bool }\n"
        let original = Data("struct Value {}\n".utf8)
        try write(changed, to: source)
        let outsideBackup = outside.appendingPathComponent("outside.source")
        try original.write(to: outsideBackup)
        let journalRoot = try writeTransactionJournal(
            status: "publishing",
            entries: [[
                "operationID": "replace-value",
                "path": "Sources/Value.swift",
                "existed": true,
                "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "0.source",
                "permissions": 420
            ]],
            in: root
        )
        try FileManager.default.createSymbolicLink(
            at: journalRoot.appendingPathComponent("backups/0.source"),
            withDestinationURL: outsideBackup
        )

        XCTAssertThrowsError(try AtomicWorkspaceTransaction.recover(projectRoot: root)) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .transactionFailed(
                    "unsafe backup file '0.source' for 'Sources/Value.swift'"
                )
            )
        }
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), changed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryValidatesEveryBackupBeforePublishingAnyRestore() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("Sources/First.swift")
        let second = root.appendingPathComponent("Sources/Second.swift")
        let changedFirst = "struct First { let changed: Bool }\n"
        let changedSecond = "struct Second { let changed: Bool }\n"
        let originalFirst = Data("struct First {}\n".utf8)
        let originalSecond = Data("struct Second {}\n".utf8)
        try write(changedFirst, to: first)
        try write(changedSecond, to: second)
        let journalRoot = try writeTransactionJournal(
            status: "publishing",
            entries: [
                [
                    "operationID": "replace-first",
                    "path": "Sources/First.swift",
                    "existed": true,
                    "backupFile": "0.source",
                    "permissions": 420
                ],
                [
                    "operationID": "replace-second",
                    "path": "Sources/Second.swift",
                    "existed": true,
                    "originalSHA256": SHA256Digest.hexDigest(originalSecond),
                    "backupFile": "1.source",
                    "permissions": 420
                ]
            ],
            backups: [
                "0.source": originalFirst,
                "1.source": originalSecond
            ],
            in: root
        )

        XCTAssertThrowsError(try AtomicWorkspaceTransaction.recover(projectRoot: root)) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .transactionFailed("missing or invalid backup hash for 'Sources/First.swift'")
            )
        }
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), changedFirst)
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), changedSecond)
        XCTAssertFalse(
            try FileManager.default.contentsOfDirectory(
                atPath: first.deletingLastPathComponent().path
            ).contains(where: { $0.hasPrefix(".swiftassist-restore-") })
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryDiscardsPreparedJournalWithoutDeletingSubsequentWork() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/New.swift")
        let journalRoot = try writeTransactionJournal(
            status: "prepared",
            entries: [[
                "operationID": "create-new",
                "path": "Sources/New.swift",
                "existed": false,
            ]],
            in: root
        )
        try write("struct SubsequentWork {}\n", to: source)

        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(
            try String(contentsOf: source, encoding: .utf8),
            "struct SubsequentWork {}\n"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryKeepsCompletedPublicationAndDiscardsJournal() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/Value.swift")
        let original = Data("struct Value {}\n".utf8)
        let published = Data("struct Value { let published: Bool }\n".utf8)
        try write(String(decoding: published, as: UTF8.self), to: source)
        let journalRoot = try writeTransactionJournal(
            status: "complete",
            entries: [[
                "operationID": "replace-value",
                "path": "Sources/Value.swift",
                "existed": true,
                "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "0.source",
                "permissions": 420,
            ]],
            backups: ["0.source": original],
            in: root
        )

        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(try Data(contentsOf: source), published)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testTransactionRejectsSymlinkParentEscape() throws {
        let root = try temporaryProject()
        let outside = try temporaryProject()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Sources/Escape"),
            withDestinationURL: outside
        )
        XCTAssertThrowsError(
            try AtomicWorkspaceTransaction.containedURL(
                "Sources/Escape/Value.swift",
                root: root,
                allowMissing: true
            )
        )
    }

    func testPlansAreByteDeterministicAcrossOutputBundles() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Model {}\n", to: root.appendingPathComponent("Sources/App/Model.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: deterministic-model
            recipe: add-stored-property@1
            target: { symbol: Model }
            property: { name: value, type: Int, default: "0" }
            ownership: in-place
            """,
            to: intentURL
        )
        let firstURL = root.appendingPathComponent("plans/first/plan.json")
        let secondURL = root.appendingPathComponent("plans/second/plan.json")
        let engine = TransformationEngine()
        let (first, _) = try await engine.plan(intentURL: intentURL, projectRoot: root, outputPlanURL: firstURL)
        let (second, _) = try await engine.plan(intentURL: intentURL, projectRoot: root, outputPlanURL: secondURL)
        XCTAssertEqual(try engine.canonicalPlanSHA256(first), try engine.canonicalPlanSHA256(second))
        XCTAssertEqual(try Data(contentsOf: firstURL), try Data(contentsOf: secondURL))
    }

    func testTamperedBlobIsRejectedBeforeShadowVerification() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Model {}\n", to: root.appendingPathComponent("Sources/App/Model.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: tampered-model
            recipe: add-stored-property@1
            target: { symbol: Model }
            property: { name: value, type: Int, default: "0" }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/tampered-model/plan.json")
        let (plan, _) = try await TransformationEngine().plan(intentURL: intentURL, projectRoot: root, outputPlanURL: planURL)
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        try write("tampered", to: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"))
        do {
            _ = try await TransformationEngine().verifyAndApply(
                planURL: planURL,
                projectRoot: root,
                approvals: ["stored-property-policy"],
                approvalProvenance: [:]
            )
            XCTFail("Expected blob tampering rejection")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .tamperedBlob(hash))
        }
    }

}
