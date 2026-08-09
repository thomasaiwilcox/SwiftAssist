import Foundation
import XCTest
@testable import SwiftAssistCore

final class OwnershipMemorySnapshotTests: XCTestCase {
    func testStoredTaskStrongCaptureProducesBoundedStaticCycle() async throws {
        let fixture = try Fixture(source: """
        final class ImportViewModel {
            var importTask: Task<Void, Never>?

            func startImport() {
                importTask = Task {
                    self.finishImport()
                }
            }

            func cancelImport() {
                importTask?.cancel()
                importTask = nil
            }

            func finishImport() {}
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let owner = try XCTUnwrap(snapshot.nodes(matching: "ImportViewModel").first)
        let task = try XCTUnwrap(snapshot.nodes(matching: "ImportViewModel.importTask").first)

        XCTAssertEqual(task.kind, .task)
        XCTAssertEqual(snapshot.outgoingEdges(from: task.id).filter {
            $0.kind == .taskCancelledBy
        }.count, 1)
        XCTAssertEqual(snapshot.outgoingEdges(from: task.id).filter {
            $0.kind == .taskClearedBy
        }.count, 1)

        let cycles = snapshot.retentionPaths(from: owner.id)
        XCTAssertEqual(cycles.count, 1)
        let cycle = try XCTUnwrap(
            cycles.first,
            "Expected a cycle. Nodes: \(snapshot.nodes.map { ($0.qualifiedName, $0.kind.rawValue) }); edges: \(snapshot.edges.map { ($0.kind.rawValue, $0.source, $0.destination) })"
        )
        XCTAssertTrue(cycle.closesCycle)
        XCTAssertEqual(cycle.edges.map(\.kind), [
            .stores, .stores, .capturesStrongly,
        ])
        XCTAssertEqual(cycle.lifecycleCompleteness, .partial)
        XCTAssertFalse(cycle.beginsAtDeclaredRoot)
    }

    func testWeakTaskCaptureIsVisibleButNotReportedAsRetainingCycle() async throws {
        let fixture = try Fixture(source: """
        final class ImportViewModel {
            var importTask: Task<Void, Never>?

            func startImport() {
                importTask = Task { [weak self] in
                    self?.finishImport()
                }
            }

            func finishImport() {}
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let owner = try XCTUnwrap(snapshot.nodes(matching: "ImportViewModel").first)

        XCTAssertTrue(snapshot.retentionPaths(from: owner.id).isEmpty)
        XCTAssertEqual(snapshot.edges(ofKind: .capturesWeakly).count, 1)
        XCTAssertTrue(snapshot.edges(ofKind: .capturesStrongly).isEmpty)
    }

    func testSnapshotRoundTripRebuildsIndexesAndPreservesDeterministicOrder() async throws {
        let fixture = try Fixture(source: """
        final class Holder {
            lazy var callback: () -> Void = { self.run() }
            func run() {}
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let first = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            lifecycleRoots: [
                LifecycleRoot(id: "application-holder", kind: "application", symbol: "Holder", source: "memory-policy")
            ]
        )
        let data = try JSONEncoder().encode(first)
        let second = try JSONDecoder().decode(OwnershipMemorySnapshot.self, from: data)
        let owner = try XCTUnwrap(second.nodes(matching: "Holder").first)

        XCTAssertEqual(first.nodes.map(\.id), second.nodes.map(\.id))
        XCTAssertEqual(first.edges.map(\.id), second.edges.map(\.id))
        XCTAssertEqual(second.retentionPaths(from: owner.id).count, 1)
        XCTAssertTrue(second.retentionPaths(from: owner.id)[0].beginsAtDeclaredRoot)
    }

    func testBuildFreeSnapshotDisclosesCompilerOwnershipAndRuntimeMemoryAbsence() async throws {
        let fixture = try Fixture(source: "struct Value {}\n")
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)

        XCTAssertEqual(
            snapshot.capabilities.first { $0.capability == .compilerOwnership }?.availability,
            .unavailable
        )
        XCTAssertEqual(
            snapshot.capabilities.first { $0.capability == .runtimeMemory }?.availability,
            .unavailable
        )
        XCTAssertTrue(snapshot.limitations.contains { $0.capability == .compilerOwnership })
        XCTAssertTrue(snapshot.limitations.contains { $0.capability == .runtimeMemory })
    }

    func testModernOwnershipContractsAreExplicitSnapshotEdges() async throws {
        let fixture = try Fixture(source: """
        struct Job: ~Copyable {}

        func inspect(_ value: borrowing [Int]) {}
        func enqueue(_ job: consuming Job) {}
        func update(_ values: inout [Int]) {}
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)

        XCTAssertEqual(snapshot.nodes(matching: "Job").first?.kind, .uniqueResource)
        XCTAssertEqual(snapshot.edges(ofKind: .borrows).count, 1)
        XCTAssertEqual(snapshot.edges(ofKind: .consumes).count, 1)
        XCTAssertEqual(snapshot.edges(ofKind: .mutablyBorrows).count, 1)
        XCTAssertEqual(snapshot.edges(ofKind: .borrows).first?.lifecycleCompleteness, .exact)
    }

    func testSpanReturnIsAConservativeLifetimeViewUntilBackingStorageIsKnown() async throws {
        let fixture = try Fixture(source: """
        func bytes(_ values: borrowing [UInt8]) -> Span<UInt8> {
            fatalError()
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)

        let edge = try XCTUnwrap(snapshot.edges(ofKind: .vendsLifetimeView).first)
        XCTAssertEqual(edge.identityCompleteness, .exact)
        XCTAssertEqual(edge.lifecycleCompleteness, .conservative)
        XCTAssertTrue(edge.detail?.contains("backing-storage") == true)
    }

    func testStoredPropertyClassificationUsesSpecificOwnershipTypeIdentifiers() async throws {
        let fixture = try Fixture(source: """
        struct NonCancellableState {}

        final class StorageOwner {
            let immutableRaw: UnsafeRawBufferPointer
            let mutableRaw: UnsafeMutableRawBufferPointer
            let typedPointer: UnsafePointer<UInt8>
            let opaquePointer: OpaquePointer
            let state: NonCancellableState
            var cancellables: Set<AnyCancellable> = []
            let bytes: MutableSpan<UInt8>
            let prioritizedTask = Task(priority: nil) {}
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        func kind(_ property: String) -> OwnershipNodeKind? {
            snapshot.nodes(matching: "StorageOwner.\(property)").first?.kind
        }

        XCTAssertEqual(kind("immutableRaw"), .rawBuffer)
        XCTAssertEqual(kind("mutableRaw"), .rawBuffer)
        XCTAssertEqual(kind("typedPointer"), .pointer)
        XCTAssertEqual(kind("opaquePointer"), .pointer)
        XCTAssertEqual(kind("state"), .storedProperty)
        XCTAssertEqual(kind("cancellables"), .subscription)
        XCTAssertEqual(kind("bytes"), .lifetimeView)
        XCTAssertEqual(kind("prioritizedTask"), .task)
    }

    func testInspectorRejectsInvalidLimitsAndHandlesOverflowingEdgeBound() async throws {
        let fixture = try Fixture(source: """
        final class Owner {
            lazy var callback: () -> Void = { self.run() }
            func run() {}
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let inspector = OwnershipMemoryInspector()

        XCTAssertThrowsError(try inspector.inspect(
            subject: "Owner",
            kind: .retention,
            in: snapshot,
            maximumItems: 0
        )) { error in
            XCTAssertEqual(error as? WorkspaceError, .invalidMaximumItems(0))
        }
        XCTAssertThrowsError(try inspector.inspect(
            subject: "Owner",
            kind: .retention,
            in: snapshot,
            maximumDepth: 0
        )) { error in
            XCTAssertEqual(error as? WorkspaceError, .invalidMaximumDepth(0))
        }

        let packet = try inspector.inspect(
            subject: "Owner",
            kind: .retention,
            in: snapshot,
            maximumItems: .max,
            maximumDepth: .max
        )
        XCTAssertEqual(packet.retentionPaths.count, 1)
        XCTAssertFalse(packet.edges.isEmpty)
    }
}

private struct Fixture {
    let root: URL

    init(source: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-ownership-memory-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try source.write(
            to: sources.appendingPathComponent("Fixture.swift"),
            atomically: true,
            encoding: .utf8
        )
    }

    func remove() {
        // best-effort: fixture teardown must not replace the test result
        try? FileManager.default.removeItem(at: root)
    }
}
