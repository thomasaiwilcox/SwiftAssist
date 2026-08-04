import Foundation
import SwiftSyntax

// strictswift:ignore-file circular-dependency -- OwnershipGraph↔OwnershipStatistics is intentional helper pattern

/// Legacy lexical ownership graph.
///
/// The graph records syntax-derived leads. It does not establish runtime roots,
/// object lifetime, leaks, use-after-free, or overlapping exclusive access.
/// New repository intelligence should consume `OwnershipMemorySnapshot`.
/// SAFETY: `@unchecked Sendable` is safe because all mutable state is isolated
/// to `GraphState`.
public final class OwnershipGraph: @unchecked Sendable {
    /// Represents a reference between objects
    public struct Reference: Codable, Hashable, Sendable {
        public let from: String
        public let to: String
        public let type: ReferenceType
        public let location: Location
        public let isEscaping: Bool
        public let isWeak: Bool

        public init(from: String, to: String, type: ReferenceType, location: Location, isEscaping: Bool = false, isWeak: Bool = false) {
            self.from = from
            self.to = to
            self.type = type
            self.location = location
            self.isEscaping = isEscaping
            self.isWeak = isWeak
        }
    }

    /// Types of references between objects
    public enum ReferenceType: String, Codable, CaseIterable, Sendable {
        case strong = "strong"
        case weak = "weak"
        case unowned = "unowned"
        case escaping = "escaping"
        case nonEscaping = "non_escaping"
        case capture = "capture"
        case parameter = "parameter"
        case returnValue = "return_value"
        case assignment = "assignment"
    }

    /// Represents an object in the ownership graph
    public struct Node: Codable, Hashable, Sendable {
        public let id: String
        public let type: String
        public let location: Location
        public let isReferenceType: Bool
        public let isEscaping: Bool
        public let lifetime: Lifetime

        public init(id: String, type: String, location: Location, isReferenceType: Bool, isEscaping: Bool = false, lifetime: Lifetime = .automatic) {
            self.id = id
            self.type = type
            self.location = location
            self.isReferenceType = isReferenceType
            self.isEscaping = isEscaping
            self.lifetime = lifetime
        }
    }

    /// Object lifetime categories
    public enum Lifetime: String, Codable, CaseIterable, Sendable {
        case automatic = "automatic"
        case manual = "manual"
        case globalStatic = "static"
        case weak = "weak"
        case unowned = "unowned"
        case escaping = "escaping"
    }

    /// Graph state - use actor isolation for thread safety
    private actor GraphState {
        var nodes: [String: Node] = [:]
        var references: Set<Reference> = []
        var escapingReferences: Set<Reference> = []
        var referencesBySource: [String: Set<Reference>] = [:]
        var referencesByTarget: [String: Set<Reference>] = [:]

        func addNode(_ node: Node) {
            nodes[node.id] = node
        }

        func addReference(_ reference: Reference) {
            guard references.insert(reference).inserted else { return }
            referencesBySource[reference.from, default: []].insert(reference)
            referencesByTarget[reference.to, default: []].insert(reference)
            if reference.isEscaping {
                escapingReferences.insert(reference)
            }
        }

        func add(nodes newNodes: [Node], references newReferences: [Reference]) {
            for node in newNodes { nodes[node.id] = node }
            for reference in newReferences { addReference(reference) }
        }

        func getAllNodes() -> [Node] {
            Array(nodes.values)
        }

        func getAllReferences() -> [Reference] {
            Array(references)
        }

        func getAllEscapingReferences() -> [Reference] {
            Array(escapingReferences)
        }

        func references(from nodeID: String) -> [Reference] {
            Array(referencesBySource[nodeID, default: []])
        }

        func references(to nodeID: String) -> [Reference] {
            Array(referencesByTarget[nodeID, default: []])
        }

        func indexedSnapshot() -> (nodes: [Node], outgoing: [String: [Reference]]) {
            (
                nodes: nodes.values.sorted { $0.id < $1.id },
                outgoing: referencesBySource.mapValues { references in
                    references.sorted(by: OwnershipGraph.referenceOrder)
                }
            )
        }

        func clear() {
            nodes.removeAll()
            references.removeAll()
            escapingReferences.removeAll()
            referencesBySource.removeAll()
            referencesByTarget.removeAll()
        }
    }

    private let graphState = GraphState()

    public init() {}

    /// Add one node. Prefer the batch API when constructing a graph.
    public func addNodeSync(_ node: Node) async {
        await graphState.addNode(node)
    }

    /// Add one reference. Prefer the batch API when constructing a graph.
    public func addReferenceSync(_ reference: Reference) async {
        await graphState.addReference(reference)
    }

    /// Batch graph construction with one actor crossing.
    public func add(nodes: [Node], references: [Reference]) async {
        await graphState.add(nodes: nodes, references: references)
    }

    /// Get all nodes
    public var allNodes: [Node] {
        get async {
            await graphState.getAllNodes()
        }
    }

    /// Get all references
    public var allReferences: [Reference] {
        get async {
            await graphState.getAllReferences()
        }
    }

    /// Get all escaping references
    public var allEscapingReferences: [Reference] {
        get async {
            await graphState.getAllEscapingReferences()
        }
    }

    /// Get references from a specific node
    public func references(from nodeId: String) async -> [Reference] {
        await graphState.references(from: nodeId)
    }

    /// Get references to a specific node
    public func references(to nodeId: String) async -> [Reference] {
        await graphState.references(to: nodeId)
    }

    /// Check if a node has escaping references
    public func hasEscapingReferences(nodeId: String) async -> Bool {
        let escapingRefs = await graphState.getAllEscapingReferences()
        return escapingRefs.contains { $0.from == nodeId }
    }

    /// Syntax-derived weak and unowned reference leads. A lead is not proof
    /// that the referenced value is destroyed before use.
    public func weakOrUnownedReferenceLeads() async -> [Reference] {
        await graphState.getAllReferences().filter {
            $0.isWeak || $0.type == .weak || $0.type == .unowned
        }
    }

    /// Unsupported legacy inference retained as a source-compatible refusal.
    @available(*, deprecated, message: "Lexical weak/unowned edges cannot prove use-after-free; use weakOrUnownedReferenceLeads()")
    public func findUseAfterFree() async -> [(node: Node, reference: Reference)] {
        []
    }

    /// Unsupported legacy inference retained as a source-compatible refusal.
    /// Runtime roots and release paths are absent from this graph.
    @available(*, deprecated, message: "A referenced node with no outgoing edge is not a leak; use OwnershipMemorySnapshot and runtime evidence")
    public func findMemoryLeaks() async -> [Node] {
        []
    }

    /// Find closed paths made from lexical strong/escaping edges. The result
    /// does not prove a runtime root, object identity, or retained lifetime.
    public func findLexicalStrongCycleCandidates() async -> [[Reference]] {
        let snapshot = await graphState.indexedSnapshot()

        var cycles: [[Reference]] = []
        var explored = Set<String>()

        for node in snapshot.nodes where node.isReferenceType && !explored.contains(node.id) {
            if let cycle = findCycle(
                from: node.id,
                adjacency: snapshot.outgoing,
                explored: &explored
            ) {
                cycles.append(cycle)
                explored.formUnion(cycle.flatMap { [$0.from, $0.to] })
            }
        }

        return cycles.sorted { lhs, rhs in
            let left = lhs.map { "\($0.from)>\($0.to)>\($0.type.rawValue)" }.joined(separator: "|")
            let right = rhs.map { "\($0.from)>\($0.to)>\($0.type.rawValue)" }.joined(separator: "|")
            return left < right
        }
    }

    @available(*, deprecated, renamed: "findLexicalStrongCycleCandidates")
    public func findRetainCycles() async -> [[Reference]] {
        await findLexicalStrongCycleCandidates()
    }

    /// Find escaping references that could cause lifetime issues
    public func findEscapingReferences() async -> [Reference] {
        return await graphState.getAllEscapingReferences()
    }

    /// Unsupported legacy inference retained as a source-compatible refusal.
    /// Line proximity cannot establish overlapping Swift exclusive access.
    @available(*, deprecated, message: "Lexical line proximity cannot prove exclusive-access overlap; use compiler diagnostics")
    public func findExclusiveAccessViolations() async -> [(access1: Reference, access2: Reference)] {
        []
    }

    /// Clear the graph
    public func clear() async {
        await graphState.clear()
    }

    /// Merge another ownership graph
    public func merge(_ other: OwnershipGraph) async {
        let otherNodes = await other.allNodes
        let otherRefs = await other.allReferences
        await graphState.add(nodes: otherNodes, references: otherRefs)
    }

    /// Get statistics about the graph
    public var statistics: OwnershipStatistics {
        get async {
            let allNodes = await graphState.getAllNodes()
            let allRefs = await graphState.getAllReferences()
            let escapingRefs = await graphState.getAllEscapingReferences()
            let cycles = await findLexicalStrongCycleCandidates()

            return OwnershipStatistics(
                nodeCount: allNodes.count,
                referenceCount: allRefs.count,
                escapingReferenceCount: escapingRefs.count,
                referenceTypeCount: ReferenceType.allCases.reduce(into: [:]) { counts, type in
                    counts[type] = allRefs.filter { $0.type == type }.count
                },
                lexicalStrongCycleCandidateCount: cycles.count
            )
        }
    }

    // MARK: - Private Helper Methods

    private func findCycle(
        from nodeID: String,
        adjacency: [String: [Reference]],
        explored: inout Set<String>
    ) -> [Reference]? {
        struct Frame {
            let nodeID: String
            var nextEdgeIndex: Int
        }

        var stack = [Frame(nodeID: nodeID, nextEdgeIndex: 0)]
        var visitingDepth = [nodeID: 0]
        var path: [Reference] = []

        while let last = stack.indices.last {
            let current = stack[last].nodeID
            let outgoing = adjacency[current, default: []]
            guard stack[last].nextEdgeIndex < outgoing.count else {
                visitingDepth[current] = nil
                explored.insert(current)
                stack.removeLast()
                if path.count >= stack.count, !path.isEmpty {
                    path.removeLast()
                }
                continue
            }

            let reference = outgoing[stack[last].nextEdgeIndex]
            stack[last].nextEdgeIndex += 1
            guard reference.type == .strong || reference.type == .escaping else { continue }
            if let cycleStart = visitingDepth[reference.to] {
                return Array(path.dropFirst(cycleStart)) + [reference]
            }
            guard !explored.contains(reference.to) else { continue }
            visitingDepth[reference.to] = stack.count
            path.append(reference)
            stack.append(Frame(nodeID: reference.to, nextEdgeIndex: 0))
        }
        return nil
    }

    private static func referenceOrder(_ lhs: Reference, _ rhs: Reference) -> Bool {
        let left = (
            lhs.from, lhs.to, lhs.type.rawValue,
            lhs.location.file.path, lhs.location.line, lhs.location.column
        )
        let right = (
            rhs.from, rhs.to, rhs.type.rawValue,
            rhs.location.file.path, rhs.location.line, rhs.location.column
        )
        if left.0 != right.0 { return left.0 < right.0 }
        if left.1 != right.1 { return left.1 < right.1 }
        if left.2 != right.2 { return left.2 < right.2 }
        if left.3 != right.3 { return left.3 < right.3 }
        if left.4 != right.4 { return left.4 < right.4 }
        return left.5 < right.5
    }

}

/// Statistics about the ownership graph
public struct OwnershipStatistics: Codable, Sendable {
    public let nodeCount: Int
    public let referenceCount: Int
    public let escapingReferenceCount: Int
    public let referenceTypeCount: [OwnershipGraph.ReferenceType: Int]
    public let lexicalStrongCycleCandidateCount: Int

    public init(
        nodeCount: Int,
        referenceCount: Int,
        escapingReferenceCount: Int,
        referenceTypeCount: [OwnershipGraph.ReferenceType: Int],
        lexicalStrongCycleCandidateCount: Int
    ) {
        self.nodeCount = nodeCount
        self.referenceCount = referenceCount
        self.escapingReferenceCount = escapingReferenceCount
        self.referenceTypeCount = referenceTypeCount
        self.lexicalStrongCycleCandidateCount = lexicalStrongCycleCandidateCount
    }

    @available(*, deprecated, message: "Use lexicalStrongCycleCandidateCount; the lexical graph does not prove retain cycles")
    public var retainCycleCount: Int {
        lexicalStrongCycleCandidateCount
    }

    @available(*, deprecated, message: "The lexical graph cannot infer memory leaks")
    public var memoryLeakCount: Int {
        0
    }
}
