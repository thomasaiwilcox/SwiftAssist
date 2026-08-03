import Foundation

struct OwnershipGraphASCIIExporter: Sendable {
    let options: OwnershipGraphVisualizer.Options

    func render(_ snapshot: OwnershipGraphVisualizationSnapshot) -> String {
        """
        ╔══════════════════════════════════════════════════════════════╗
        ║                    OWNERSHIP GRAPH                           ║
        ╠══════════════════════════════════════════════════════════════╣

        """
        + statisticsSection(snapshot.statistics)
        + nodesSection(snapshot)
        + referencesSection(snapshot.references)
        + issuesSection(snapshot)
        + """
        ╚══════════════════════════════════════════════════════════════╝

        Legend: 🔄 = In retain cycle  ⚠️ = Potential leak
                REF = Reference type  VAL = Value type
        """
    }

    private func statisticsSection(_ statistics: OwnershipStatistics) -> String {
        """
        ║ STATISTICS                                                   ║
        ║ ─────────────────────────────────────────────────────────── ║
        ║  Nodes:              \(String(format: "%-10d", statistics.nodeCount))                           ║
        ║  References:         \(String(format: "%-10d", statistics.referenceCount))                           ║
        ║  Escaping Refs:      \(String(format: "%-10d", statistics.escapingReferenceCount))                           ║
        ║  Retain Cycles:      \(String(format: "%-10d", statistics.retainCycleCount))                           ║
        ║  Potential Leaks:    \(String(format: "%-10d", statistics.memoryLeakCount))                           ║
        ╠══════════════════════════════════════════════════════════════╣

        """
    }

    private func nodesSection(_ snapshot: OwnershipGraphVisualizationSnapshot) -> String {
        var output = "║ NODES                                                        ║\n"
        output += "║ ─────────────────────────────────────────────────────────── ║\n"

        for (index, node) in snapshot.nodes.enumerated() {
            let marker: String
            if options.highlightProblems && snapshot.leakNodeIDs.contains(node.id) {
                marker = "⚠️"
            } else if options.highlightProblems && snapshot.cycleNodeIDs.contains(node.id) {
                marker = "🔄"
            } else {
                marker = "  "
            }
            let refType = node.isReferenceType ? "REF" : "VAL"
            output += "║ \(marker) [\(String(format: "%3d", index + 1))] \(truncate(node.id, to: 35)) (\(refType)) ║\n"
            if options.includeNodeDetails {
                output += "║       Type: \(truncate(node.type, to: 40))    ║\n"
                output += "║       Lifetime: \(node.lifetime.rawValue.padding(toLength: 37, withPad: " ", startingAt: 0)) ║\n"
            }
        }

        if snapshot.omittedNodeCount > 0 {
            output += "║       ... and \(snapshot.omittedNodeCount) more nodes                      ║\n"
        }
        return output + "╠══════════════════════════════════════════════════════════════╣\n"
    }

    private func referencesSection(_ references: [OwnershipGraph.Reference]) -> String {
        var output = "║ REFERENCES                                                   ║\n"
        output += "║ ─────────────────────────────────────────────────────────── ║\n"
        let referencesByType = Dictionary(grouping: references, by: \.type)

        for type in OwnershipGraph.ReferenceType.allCases {
            guard let typedReferences = referencesByType[type] else { continue }
            output += "║ \(type.rawValue.uppercased()) (\(typedReferences.count))                                          ║\n"
            for reference in typedReferences.prefix(5) {
                output += "║   \(truncate(reference.from, to: 20)) \(arrow(for: type)) \(truncate(reference.to, to: 20)) ║\n"
            }
            if typedReferences.count > 5 {
                output += "║   ... and \(typedReferences.count - 5) more                                    ║\n"
            }
        }
        return output + "╠══════════════════════════════════════════════════════════════╣\n"
    }

    private func issuesSection(_ snapshot: OwnershipGraphVisualizationSnapshot) -> String {
        guard options.highlightProblems else { return "" }
        var output = "║ POTENTIAL ISSUES                                             ║\n"
        output += "║ ─────────────────────────────────────────────────────────── ║\n"

        if snapshot.cycles.isEmpty && snapshot.leaks.isEmpty,
           snapshot.omittedCycleCount == 0,
           snapshot.omittedLeakCount == 0 {
            return output + "║ ✅ No issues detected                                        ║\n"
        }
        if !snapshot.cycles.isEmpty {
            output += "║ 🔄 RETAIN CYCLES DETECTED: \(snapshot.cycles.count)                              ║\n"
            for (index, cycle) in snapshot.cycles.prefix(3).enumerated() {
                let cycleDescription = cycle.map(\.from).joined(separator: " → ")
                output += "║    Cycle \(index + 1): \(truncate(cycleDescription, to: 43)) ║\n"
            }
        }
        if !snapshot.leaks.isEmpty {
            output += "║ ⚠️ POTENTIAL MEMORY LEAKS: \(snapshot.leaks.count)                             ║\n"
            for leak in snapshot.leaks.prefix(5) {
                output += "║    • \(truncate(leak.id, to: 50))  ║\n"
            }
        }
        if snapshot.omittedCycleCount > 0 || snapshot.omittedLeakCount > 0 {
            output += "║ ⚠️ Additional issues exist in omitted nodes                  ║\n"
            if snapshot.omittedCycleCount > 0 {
                output += "║    Retain cycles not displayed: \(snapshot.omittedCycleCount)                         ║\n"
            }
            if snapshot.omittedLeakCount > 0 {
                output += "║    Potential leaks not displayed: \(snapshot.omittedLeakCount)                        ║\n"
            }
        }
        return output
    }

    private func arrow(for type: OwnershipGraph.ReferenceType) -> String {
        switch type {
        case .strong: "──▶"
        case .weak: "- -▷"
        case .unowned: "···▷"
        case .escaping: "══▶"
        case .capture: "──○"
        default: "──→"
        }
    }

    private func truncate(_ string: String, to length: Int) -> String {
        if string.count <= length {
            return string.padding(toLength: length, withPad: " ", startingAt: 0)
        }
        return String(string.prefix(length - 3)) + "..."
    }
}
