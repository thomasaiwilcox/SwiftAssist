import Foundation

struct OwnershipGraphVisualizationSnapshot: Sendable {
    let nodes: [OwnershipGraph.Node]
    let references: [OwnershipGraph.Reference]
    let statistics: OwnershipStatistics
    let cycles: [[OwnershipGraph.Reference]]
    let leaks: [OwnershipGraph.Node]
    let cycleNodeIDs: Set<String>
    let leakNodeIDs: Set<String>
    let escapingNodeIDs: Set<String>
    let omittedNodeCount: Int
    let omittedCycleCount: Int
    let omittedLeakCount: Int

    static func capture(
        graph: OwnershipGraph,
        maximumNodeCount: Int
    ) async -> OwnershipGraphVisualizationSnapshot {
        let allNodes = (await graph.allNodes).sorted(by: nodePrecedes)
        let allReferences = (await graph.allReferences).sorted(by: referencePrecedes)
        let allCycles = canonicalCycles(await graph.findLexicalStrongCycleCandidates())
        // The lexical graph has no runtime roots or release-path coverage and
        // therefore intentionally emits no leak set.
        let allLeaks: [OwnershipGraph.Node] = []
        let escapingReferences = await graph.allEscapingReferences

        let limit = max(0, maximumNodeCount)
        let nodes = Array(allNodes.prefix(limit))
        let omittedNodeCount = allNodes.count - nodes.count
        let displayedNodeIDs = Set(nodes.map(\.id))
        let references = allReferences.filter {
            displayedNodeIDs.contains($0.from) && displayedNodeIDs.contains($0.to)
        }
        let cycles = allCycles.filter { cycle in
            cycle.allSatisfy {
                displayedNodeIDs.contains($0.from) && displayedNodeIDs.contains($0.to)
            }
        }
        let leaks = allLeaks.filter { displayedNodeIDs.contains($0.id) }

        let referenceTypeCount = allReferences.reduce(into: [OwnershipGraph.ReferenceType: Int]()) {
            $0[$1.type, default: 0] += 1
        }
        let statistics = OwnershipStatistics(
            nodeCount: allNodes.count,
            referenceCount: allReferences.count,
            escapingReferenceCount: escapingReferences.count,
            referenceTypeCount: referenceTypeCount,
            lexicalStrongCycleCandidateCount: allCycles.count
        )

        return OwnershipGraphVisualizationSnapshot(
            nodes: nodes,
            references: references,
            statistics: statistics,
            cycles: cycles,
            leaks: leaks,
            cycleNodeIDs: Set(cycles.flatMap { $0.flatMap { [$0.from, $0.to] } }),
            leakNodeIDs: Set(leaks.map(\.id)),
            escapingNodeIDs: Set(escapingReferences.map(\.from))
                .union(allNodes.lazy.filter(\.isEscaping).map(\.id))
                .intersection(displayedNodeIDs),
            omittedNodeCount: omittedNodeCount,
            omittedCycleCount: allCycles.count - cycles.count,
            omittedLeakCount: allLeaks.count - leaks.count
        )
    }

    private static func nodePrecedes(
        _ lhs: OwnershipGraph.Node,
        _ rhs: OwnershipGraph.Node
    ) -> Bool {
        let lhsKey = nodeKey(lhs)
        let rhsKey = nodeKey(rhs)
        return lhsKey < rhsKey
    }

    private static func referencePrecedes(
        _ lhs: OwnershipGraph.Reference,
        _ rhs: OwnershipGraph.Reference
    ) -> Bool {
        referenceKey(lhs) < referenceKey(rhs)
    }

    private static func canonicalCycles(
        _ cycles: [[OwnershipGraph.Reference]]
    ) -> [[OwnershipGraph.Reference]] {
        cycles
            .map(canonicalCycle)
            .sorted { cycleKey($0) < cycleKey($1) }
    }

    private static func canonicalCycle(
        _ cycle: [OwnershipGraph.Reference]
    ) -> [OwnershipGraph.Reference] {
        guard cycle.count > 1 else { return cycle }
        let start = cycle.indices.min {
            referenceKey(cycle[$0]) < referenceKey(cycle[$1])
        } ?? cycle.startIndex
        return Array(cycle[start...]) + Array(cycle[..<start])
    }

    private static func nodeKey(_ node: OwnershipGraph.Node) -> String {
        [
            node.id,
            node.type,
            node.location.file.path,
            String(node.location.line),
            String(node.location.column),
            node.lifetime.rawValue,
            String(node.isReferenceType),
            String(node.isEscaping)
        ].joined(separator: "\u{0}")
    }

    private static func referenceKey(_ reference: OwnershipGraph.Reference) -> String {
        [
            reference.from,
            reference.to,
            reference.type.rawValue,
            reference.location.file.path,
            String(reference.location.line),
            String(reference.location.column),
            String(reference.isEscaping),
            String(reference.isWeak)
        ].joined(separator: "\u{0}")
    }

    private static func cycleKey(_ cycle: [OwnershipGraph.Reference]) -> String {
        cycle.map(referenceKey).joined(separator: "\u{1}")
    }
}

struct OwnershipGraphColorPalette: Sendable {
    let normal: String
    let cycle: String
    let leak: String
    let escaping: String

    init(_ scheme: OwnershipGraphVisualizer.Options.ColorScheme) {
        switch scheme {
        case .default:
            normal = "#add8e6"
            cycle = "#ff6b6b"
            leak = "#ffa500"
            escaping = "#ffff00"
        case .dark:
            normal = "#475569"
            cycle = "#dc2626"
            leak = "#d97706"
            escaping = "#ca8a04"
        case .colorblind:
            normal = "#56b4e9"
            cycle = "#cc79a7"
            leak = "#e69f00"
            escaping = "#f0e442"
        }
    }
}
