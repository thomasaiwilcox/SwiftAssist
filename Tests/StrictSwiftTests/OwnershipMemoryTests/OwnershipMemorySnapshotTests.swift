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

    func testContractedCallableDerivesSignatureEffectsAndEvaluations() async throws {
        let fixture = try Fixture(source: """
        struct Resource: ~Copyable {}

        final class Processor {
            var stored: Resource?

            func run(
                _ value: consuming Resource,
                completion: @escaping () -> Void
            ) {
                stored = value
                Task.detached {
                    print(value)
                }
                completion()
            }
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let contract = NormalizedOwnershipContract(
            id: "processor-value",
            subject: OwnershipContractSubject(
                module: "App",
                symbol: "Processor.run",
                kind: .parameter,
                parameter: "value"
            ),
            model: .unique,
            transfer: OwnershipTransferPolicy(mode: .required),
            escape: OwnershipEscapePolicy(
                storedProperty: .forbidden,
                detachedTask: .forbidden
            ),
            origins: [.general],
            contributingPolicyIDs: ["processor-value"]
        )
        let snapshot = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            contracts: OwnershipContractRegistry(contracts: [contract])
        )

        let signature = try XCTUnwrap(snapshot.signatures(matching: "Processor.run").first)
        XCTAssertEqual(
            signature.parameters.first { $0.name == "value" }?.convention,
            .explicitConsuming
        )
        XCTAssertEqual(
            signature.parameters.first { $0.name == "completion" }?.closureConvention,
            .escaping
        )
        XCTAssertTrue(signature.effects.contains {
            $0.kind == .storesParameter && $0.parameter == "value"
        })
        XCTAssertTrue(signature.effects.contains {
            $0.kind == .transfersToDetachedTask && $0.parameter == "value"
        })
        XCTAssertTrue(snapshot.contractEvaluations.contains {
            $0.requirement == .transferPolicy && $0.status == .satisfied
        })
        XCTAssertTrue(snapshot.contractEvaluations.contains {
            $0.requirement == .escapePolicy &&
                $0.requirementDetail.hasPrefix("storedProperty") &&
                $0.status == .violated
        })
        XCTAssertTrue(snapshot.contractEvaluations.contains {
            $0.requirement == .escapePolicy &&
                $0.requirementDetail.hasPrefix("detachedTask") &&
                $0.status == .violated
        })
    }

    func testOverloadedContractWithoutSignatureIsUnassessable() async throws {
        let fixture = try Fixture(source: """
        struct Resource {}
        func save(_ value: Resource) {}
        func save(_ value: borrowing Resource, count: Int) {}
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let contract = NormalizedOwnershipContract(
            id: "save-value",
            subject: OwnershipContractSubject(
                module: "App",
                symbol: "save",
                kind: .parameter,
                parameter: "value"
            ),
            model: .unspecified,
            origins: [.general],
            contributingPolicyIDs: ["save-value"]
        )
        let snapshot = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            contracts: OwnershipContractRegistry(contracts: [contract])
        )

        XCTAssertEqual(snapshot.contractEvaluations.count, 1)
        XCTAssertEqual(snapshot.contractEvaluations[0].status, .unassessable)
        XCTAssertEqual(snapshot.contractEvaluations[0].resolution.status, .ambiguous)
    }

    func testTypedSemanticImpactIsSeparatedAndDeterministicallyOrdered() async throws {
        let fixture = try Fixture(source: """
        func save() {}
        func first() { save() }
        func second() { save() }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let structural = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let save = try XCTUnwrap(structural.nodes(matching: "save").first)
        let first = try XCTUnwrap(structural.nodes(matching: "first").first)
        let second = try XCTUnwrap(structural.nodes(matching: "second").first)
        let artifact = String(repeating: "a", count: 64)
        let overlay = WorkspaceEvidenceOverlay(
            semanticRelations: [
                WorkspaceSemanticRelation(
                    id: "z-second",
                    kind: .calls,
                    source: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: second.id),
                    destination: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: save.id),
                    location: second.location,
                    coverage: .exact,
                    supportingArtifactSHA256: artifact
                ),
                WorkspaceSemanticRelation(
                    id: "a-first",
                    kind: .calls,
                    source: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: first.id),
                    destination: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: save.id),
                    location: first.location,
                    coverage: .exact,
                    supportingArtifactSHA256: artifact
                ),
            ],
            capabilityStatuses: [
                WorkspaceCapabilityStatus(
                    capability: .semantic,
                    availability: .available,
                    provenance: .semantic,
                    authoritative: true,
                    detail: "Complete typed semantic relations for the fixture."
                ),
            ],
            supportingArtifactSHA256: [artifact]
        )
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace, overlay: overlay)
        let impact = OwnershipImpactAnalyzer().inspect(
            subject: "save",
            workspace: workspace,
            ownership: snapshot
        )

        XCTAssertEqual(impact.resolvedCallSites.map(\.relationID), ["a-first", "z-second"])
        XCTAssertFalse(impact.possibleNameMatches.groups.isEmpty)
        XCTAssertTrue(impact.unavailableDimensions.isEmpty)

        let tiedLocation = try XCTUnwrap(impact.resolvedCallSites.first?.location)
        let tiedIdentity = WorkspaceSemanticIdentity(
            kind: .structuralNodeID,
            value: "same-source"
        )
        let tiedItems = ["z-relation", "a-relation"].map {
            ResolvedOwnershipImpactItem(
                relationID: $0,
                sourceIdentity: tiedIdentity,
                destinationIdentity: WorkspaceSemanticIdentity(
                    kind: .structuralNodeID,
                    value: "same-destination"
                ),
                location: tiedLocation,
                coverage: .exact,
                supportingArtifactSHA256: artifact
            )
        }
        let tieBroken = OwnershipImpactReport(
            resolvedCallSites: tiedItems,
            resolvedRequirements: [],
            conformingImplementations: [],
            possibleNameMatches: impact.possibleNameMatches,
            unavailableDimensions: []
        )
        XCTAssertEqual(tieBroken.resolvedCallSites.map(\.relationID), ["a-relation", "z-relation"])
    }

    func testResolvedOwnerPolicyAndUniqueAliasUseTypedSemanticCoverage() async throws {
        let fixture = try Fixture(source: """
        final class AppOwner {}
        final class Service {}
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let structural = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let owner = try XCTUnwrap(structural.nodes(matching: "AppOwner").first)
        let service = try XCTUnwrap(structural.nodes(matching: "Service").first)
        let artifact = String(repeating: "b", count: 64)
        let overlay = WorkspaceEvidenceOverlay(
            semanticRelations: [WorkspaceSemanticRelation(
                id: "owner-service",
                kind: .aliasesStrongly,
                source: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: owner.id),
                destination: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: service.id),
                coverage: .exact,
                supportingArtifactSHA256: artifact
            )],
            capabilityStatuses: [WorkspaceCapabilityStatus(
                capability: .semantic,
                availability: .available,
                provenance: .semantic,
                authoritative: true,
                detail: "Complete relation coverage."
            )],
            supportingArtifactSHA256: [artifact]
        )
        let rootContract = NormalizedOwnershipContract(
            id: "service-root",
            subject: OwnershipContractSubject(module: "App", symbol: "Service", kind: .service),
            model: .repositoryRoot,
            permittedOwners: ["AppOwner"],
            origins: [.general],
            contributingPolicyIDs: ["service-root"]
        )
        let rootSnapshot = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: overlay,
            contracts: OwnershipContractRegistry(contracts: [rootContract])
        )
        XCTAssertTrue(rootSnapshot.contractEvaluations.contains {
            $0.requirement == .ownerPolicy && $0.status == .satisfied
        })

        let forbiddenOwner = NormalizedOwnershipContract(
            id: "service-forbidden-owner",
            subject: OwnershipContractSubject(module: "App", symbol: "Service", kind: .service),
            model: .repositoryRoot,
            forbiddenOwners: ["AppOwner"],
            origins: [.general],
            contributingPolicyIDs: ["service-forbidden-owner"]
        )
        let forbiddenOwnerSnapshot = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: overlay,
            contracts: OwnershipContractRegistry(contracts: [forbiddenOwner])
        )
        XCTAssertTrue(forbiddenOwnerSnapshot.contractEvaluations.contains {
            $0.requirement == .ownerPolicy && $0.status == .violated &&
                $0.detail.contains("AppOwner")
        })

        let unique = NormalizedOwnershipContract(
            id: "service-unique",
            subject: OwnershipContractSubject(module: "App", symbol: "Service", kind: .service),
            model: .unique,
            origins: [.general],
            contributingPolicyIDs: ["service-unique"]
        )
        let uniqueSnapshot = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: overlay,
            contracts: OwnershipContractRegistry(contracts: [unique])
        )
        XCTAssertTrue(uniqueSnapshot.contractEvaluations.contains {
            $0.requirement == .ownershipModel && $0.status == .violated &&
                $0.observedEdgeIDs == ["semantic:owner-service"]
        })
    }

    func testStoredClosureEscapeAndReplacementPolicyAreSourceVisible() async throws {
        let fixture = try Fixture(source: """
        final class Value {}
        final class Owner {
            var callback: (() -> Void)?
            var task: Task<Void, Never>?

            func install(_ value: Value) {
                callback = { print(value) }
            }

            func replace() {
                task = Task {}
            }
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let closureContract = NormalizedOwnershipContract(
            id: "no-stored-closure",
            subject: OwnershipContractSubject(
                module: "App", symbol: "Owner.install", kind: .parameter, parameter: "value"
            ),
            model: .unspecified,
            escape: OwnershipEscapePolicy(storedClosure: .forbidden),
            origins: [.general],
            contributingPolicyIDs: ["no-stored-closure"]
        )
        let lifecycle = NormalizedOwnershipContract(
            id: "owner-task",
            subject: OwnershipContractSubject(
                module: "App", symbol: "Owner.task", kind: .task
            ),
            model: .lifecycleOwned,
            lifecycleRequirements: OwnershipLifecycleRequirements(
                owner: "Owner",
                member: "task",
                kind: "stored-task",
                cancellation: [],
                clearing: [],
                resultConsumer: nil,
                errorConsumer: nil,
                replacementPolicy: "cancel-before-replace"
            ),
            origins: [.lifecycle],
            contributingPolicyIDs: ["owner-task"]
        )
        let snapshot = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            contracts: OwnershipContractRegistry(contracts: [closureContract, lifecycle])
        )

        XCTAssertTrue(snapshot.contractEvaluations.contains {
            $0.contractID == "no-stored-closure" && $0.requirement == .escapePolicy &&
                $0.status == .violated
        })
        XCTAssertTrue(snapshot.contractEvaluations.contains {
            $0.contractID == "owner-task" && $0.requirement == .lifecycle &&
                $0.status == .violated && $0.detail.contains("does not cancel")
        })
    }

    func testShadowingTaskParameterDoesNotImpersonateStoredTaskLifecycle() async throws {
        let fixture = try Fixture(source: """
        final class Owner {
            var task: Task<Void, Never>?

            func install(task: Task<Void, Never>) {
                task.cancel()
            }

            func cancelStored() {
                self.task?.cancel()
            }

            func cancelViaAlias() {
                let stored = self.task
                stored?.cancel()
            }
        }
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let task = try XCTUnwrap(snapshot.nodes(matching: "Owner.task").first)
        let cancellers = snapshot.outgoingEdges(from: task.id).filter {
            $0.kind == .taskCancelledBy
        }.compactMap { snapshot.node(id: $0.destination)?.name }

        XCTAssertEqual(cancellers, ["cancelStored", "cancelViaAlias"])
    }

    func testPermittedActorTransferRequiresSemanticCapability() async throws {
        let fixture = try Fixture(source: """
        final class Value {}
        actor Destination {}
        """)
        defer { fixture.remove() }

        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let structural = OwnershipMemorySnapshotBuilder().build(from: workspace)
        let value = try XCTUnwrap(structural.nodes(matching: "Value").first)
        let destination = try XCTUnwrap(structural.nodes(matching: "Destination").first)
        let artifact = String(repeating: "c", count: 64)
        let relation = WorkspaceSemanticRelation(
            id: "actor-transfer",
            kind: .transfersToActor,
            source: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: value.id),
            destination: WorkspaceSemanticIdentity(kind: .structuralNodeID, value: destination.id),
            coverage: .exact,
            supportingArtifactSHA256: artifact
        )
        let contract = NormalizedOwnershipContract(
            id: "actor-value",
            subject: OwnershipContractSubject(module: "App", symbol: "Value", kind: .type),
            model: .shared,
            escape: OwnershipEscapePolicy(actorState: .permitted),
            origins: [.general],
            contributingPolicyIDs: ["actor-value"]
        )
        let incomplete = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: WorkspaceEvidenceOverlay(
                semanticRelations: [relation],
                supportingArtifactSHA256: [artifact]
            ),
            contracts: OwnershipContractRegistry(contracts: [contract])
        )
        XCTAssertTrue(incomplete.contractEvaluations.contains {
            $0.requirement == .escapePolicy && $0.status == .unassessable
        })

        let complete = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: WorkspaceEvidenceOverlay(
                semanticRelations: [relation],
                capabilityStatuses: [WorkspaceCapabilityStatus(
                    capability: .semantic,
                    availability: .available,
                    provenance: .semantic,
                    authoritative: true,
                    detail: "Complete transfer coverage."
                )],
                supportingArtifactSHA256: [artifact]
            ),
            contracts: OwnershipContractRegistry(contracts: [contract])
        )
        XCTAssertTrue(complete.contractEvaluations.contains {
            $0.requirement == .escapePolicy && $0.status == .satisfied
        })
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
