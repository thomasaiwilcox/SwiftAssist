import Foundation

// strictswift:ignore-file circular-dependency -- OwnershipGraph↔OwnershipStatistics is intentional helper pattern

/// Visualizer for the OwnershipGraph that can export to DOT format and ASCII art
public struct OwnershipGraphVisualizer: Sendable {
    
    /// Output format for visualization
    public enum OutputFormat: String, CaseIterable, Sendable {
        case dot = "dot"          // GraphViz DOT format
        case ascii = "ascii"      // ASCII art diagram
        case json = "json"        // JSON representation
        case mermaid = "mermaid"  // Mermaid diagram format
    }
    
    /// Visualization options
    public struct Options: Sendable {
        /// Include node details (type, lifetime, etc.)
        public var includeNodeDetails: Bool = true
        
        /// Include reference details (type, escaping, etc.)
        public var includeReferenceDetails: Bool = true
        
        /// Highlight advisory lexical cycle and escaping-reference leads.
        public var highlightProblems: Bool = true
        
        /// Maximum nodes to display (for large graphs)
        public var maxNodes: Int = 100
        
        /// Group nodes by file
        public var groupByFile: Bool = true
        
        /// Color scheme for DOT output
        public var colorScheme: ColorScheme = .default
        
        public init() {}
        
        public enum ColorScheme: String, Sendable {
            case `default` = "default"
            case dark = "dark"
            case colorblind = "colorblind"
        }
    }
    
    private let graph: OwnershipGraph
    private let options: Options
    
    public init(graph: OwnershipGraph, options: Options = Options()) {
        self.graph = graph
        self.options = options
    }
    
    /// Export the graph to the specified format
    public func export(format: OutputFormat) async -> String {
        let snapshot = await OwnershipGraphVisualizationSnapshot.capture(
            graph: graph,
            maximumNodeCount: options.maxNodes
        )
        switch format {
        case .dot:
            return exportToDOT(snapshot)
        case .ascii:
            return OwnershipGraphASCIIExporter(options: options).render(snapshot)
        case .json:
            return exportToJSON(snapshot)
        case .mermaid:
            return exportToMermaid(snapshot)
        }
    }
    
    /// Export to a file
    public func exportToFile(format: OutputFormat, path: URL) async throws {
        let content = await export(format: format)
        try content.write(to: path, atomically: true, encoding: .utf8)
    }
    
    // MARK: - DOT Format Export
    
    private func exportToDOT(_ snapshot: OwnershipGraphVisualizationSnapshot) -> String {
        var output = """
        digraph OwnershipGraph {
            // Graph settings
            rankdir=TB;
            node [shape=box, style=filled, fontname="Helvetica"];
            edge [fontname="Helvetica", fontsize=10];
            
        """
        
        // Group nodes by file if requested
        if options.groupByFile {
            let nodesByFile = Dictionary(grouping: snapshot.nodes) { node in
                node.location.file.lastPathComponent
            }
            
            for fileName in nodesByFile.keys.sorted() {
                guard let nodes = nodesByFile[fileName] else { continue }
                output += "    subgraph \"cluster_\(sanitize(fileName))\" {\n"
                output += "        label=\"\(fileName)\";\n"
                output += "        style=dashed;\n"
                
                for node in nodes {
                    output += "        \(nodeToDOT(node, snapshot: snapshot))\n"
                }
                
                output += "    }\n\n"
            }
        } else {
            for node in snapshot.nodes {
                output += "    \(nodeToDOT(node, snapshot: snapshot))\n"
            }
        }
        
        output += "\n    // References\n"
        
        for reference in snapshot.references {
            let isCyclic = snapshot.cycleNodeIDs.contains(reference.from)
                && snapshot.cycleNodeIDs.contains(reference.to)
            output += "    \(referenceToDOT(reference, isCyclic: isCyclic))\n"
        }
        
        if options.highlightProblems && hasHighlightedProblems(snapshot) {
            output += dotLegend
        }
        
        output += "}\n"
        return output
    }
    
    private func nodeToDOT(
        _ node: OwnershipGraph.Node,
        snapshot: OwnershipGraphVisualizationSnapshot
    ) -> String {
        let palette = OwnershipGraphColorPalette(options.colorScheme)
        var color = palette.normal
        if options.highlightProblems {
            if snapshot.cycleNodeIDs.contains(node.id) {
                color = palette.cycle
            } else if snapshot.leakNodeIDs.contains(node.id) {
                color = palette.leak
            } else if snapshot.escapingNodeIDs.contains(node.id) {
                color = palette.escaping
            }
        }
        
        var label = sanitize(node.id)
        if options.includeNodeDetails {
            label += "\\n[\(node.type)]"
            label += "\\nlifetime: \(node.lifetime.rawValue)"
            if node.isReferenceType {
                label += "\\n(reference type)"
            }
        }
        
        return "\"\(sanitize(node.id))\" [label=\"\(label)\", fillcolor=\"\(color)\"];"
    }
    
    private func referenceToDOT(_ reference: OwnershipGraph.Reference, isCyclic: Bool) -> String {
        var style = ""
        var color = "black"
        
        switch reference.type {
        case .strong:
            style = "solid"
            color = isCyclic ? OwnershipGraphColorPalette(options.colorScheme).cycle : "black"
        case .weak:
            style = "dashed"
            color = "blue"
        case .unowned:
            style = "dotted"
            color = "purple"
        case .escaping:
            style = "bold"
            color = "orange"
        case .capture:
            style = "dashed"
            color = "green"
        default:
            style = "solid"
            color = "gray"
        }
        
        var label = reference.type.rawValue
        if options.includeReferenceDetails && reference.isEscaping {
            label += " (escaping)"
        }
        
        return "\"\(sanitize(reference.from))\" -> \"\(sanitize(reference.to))\" [label=\"\(label)\", style=\(style), color=\"\(color)\"];"
    }
    
    // MARK: - JSON Format Export
    
    private func exportToJSON(_ snapshot: OwnershipGraphVisualizationSnapshot) -> String {
        let cycleJSON: [[[String: String]]] = snapshot.cycles.map { cycle in
            cycle.map { reference in
                ["from": reference.from, "to": reference.to]
            }
        }
        let jsonObject: [String: Any] = [
            "statistics": [
                "nodeCount": snapshot.statistics.nodeCount,
                "referenceCount": snapshot.statistics.referenceCount,
                "escapingReferenceCount": snapshot.statistics.escapingReferenceCount,
                "lexicalStrongCycleCandidateCount": snapshot.statistics.lexicalStrongCycleCandidateCount,
                "runtimeLeakCount": NSNull()
            ],
            "nodes": snapshot.nodes.map { node in
                [
                    "id": node.id,
                    "type": node.type,
                    "isReferenceType": node.isReferenceType,
                    "isEscaping": node.isEscaping,
                    "lifetime": node.lifetime.rawValue,
                    "location": [
                        "file": node.location.file.path,
                        "line": node.location.line,
                        "column": node.location.column
                    ]
                ] as [String: Any]
            },
            "references": snapshot.references.map { ref in
                [
                    "from": ref.from,
                    "to": ref.to,
                    "type": ref.type.rawValue,
                    "isEscaping": ref.isEscaping,
                    "isWeak": ref.isWeak,
                    "location": [
                        "file": ref.location.file.path,
                        "line": ref.location.line,
                        "column": ref.location.column
                    ]
                ] as [String: Any]
            },
            "issues": [
                "lexicalStrongCycleCandidates": cycleJSON,
                "runtimeLeaks": NSNull(),
                "omittedLexicalStrongCycleCandidateCount": snapshot.omittedCycleCount,
                "authority": "advisory",
                "limitation": "The lexical graph cannot establish runtime roots, leaks, use-after-free, or exclusive-access overlap."
            ] as [String: Any],
            "truncation": [
                "omittedNodeCount": snapshot.omittedNodeCount,
                "issuesOmitted": snapshot.omittedCycleCount > 0 || snapshot.omittedLeakCount > 0
            ] as [String: Any]
        ]
        
        if let jsonData = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.prettyPrinted, .sortedKeys]),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            return jsonString
        }
        
        return "{\"error\": \"Failed to serialize graph\"}"
    }
    
    // MARK: - Mermaid Format Export
    
    private func exportToMermaid(_ snapshot: OwnershipGraphVisualizationSnapshot) -> String {
        var output = "graph TD\n"
        let palette = OwnershipGraphColorPalette(options.colorScheme)
        
        // Define node styles
        output += "    %% Styles\n"
        output += "    classDef normal fill:\(palette.normal),stroke:#333\n"
        output += "    classDef cycle fill:\(palette.cycle),stroke:#333\n"
        output += "    classDef leak fill:\(palette.leak),stroke:#333\n"
        output += "    classDef escaping fill:\(palette.escaping),stroke:#333\n\n"
        
        // Output nodes
        output += "    %% Nodes\n"
        for node in snapshot.nodes {
            let nodeId = mermaidSafe(node.id)
            let label = options.includeNodeDetails ? 
                "\(node.type)\\n\(node.lifetime.rawValue)" : node.type
            
            if node.isReferenceType {
                output += "    \(nodeId)[\"\(label)\"]\n"
            } else {
                output += "    \(nodeId)(\"\(label)\")\n"
            }
            
            output += "    class \(nodeId) \(mermaidStyle(for: node, snapshot: snapshot))\n"
        }
        
        output += "\n    %% References\n"
        
        for reference in snapshot.references {
            let fromId = mermaidSafe(reference.from)
            let toId = mermaidSafe(reference.to)
            let arrow = mermaidArrowForType(reference.type)
            let label = options.includeReferenceDetails ? "|" + reference.type.rawValue + "|" : ""
            
            output += "    \(fromId) \(arrow)\(label) \(toId)\n"
        }
        
        return output
    }

    private func mermaidStyle(
        for node: OwnershipGraph.Node,
        snapshot: OwnershipGraphVisualizationSnapshot
    ) -> String {
        guard options.highlightProblems else { return "normal" }
        if snapshot.cycleNodeIDs.contains(node.id) { return "cycle" }
        if snapshot.leakNodeIDs.contains(node.id) { return "leak" }
        if snapshot.escapingNodeIDs.contains(node.id) { return "escaping" }
        return "normal"
    }
    
    private func mermaidArrowForType(_ type: OwnershipGraph.ReferenceType) -> String {
        switch type {
        case .strong: return "-->"
        case .weak: return "-.->"
        case .unowned: return "..>"
        case .escaping: return "==>"
        case .capture: return "--o"
        default: return "-->"
        }
    }
    
    private func mermaidSafe(_ id: String) -> String {
        return id.replacingOccurrences(of: ".", with: "_")
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "#", with: "_")
    }
    
    // MARK: - Helper Methods

    private var dotLegend: String {
        let palette = OwnershipGraphColorPalette(options.colorScheme)
        return """

            // Legend
            subgraph cluster_legend {
                label="Legend";
                style=filled;
                fillcolor=lightgrey;

                legend_normal [label="Normal Node", fillcolor="\(palette.normal)"];
                legend_cycle [label="Lexical Strong-Cycle Candidate", fillcolor="\(palette.cycle)"];
                legend_escaping [label="Escaping", fillcolor="\(palette.escaping)"];
            }

        """
    }

    private func hasHighlightedProblems(
        _ snapshot: OwnershipGraphVisualizationSnapshot
    ) -> Bool {
        !snapshot.cycleNodeIDs.isEmpty
            || !snapshot.leakNodeIDs.isEmpty
            || !snapshot.escapingNodeIDs.isEmpty
    }
    
    private func sanitize(_ string: String) -> String {
        return string.replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
    
}

// MARK: - OwnershipGraph Extension for Visualization

extension OwnershipGraph {
    /// Create a visualizer for this graph
    public func visualizer(options: OwnershipGraphVisualizer.Options = .init()) -> OwnershipGraphVisualizer {
        return OwnershipGraphVisualizer(graph: self, options: options)
    }
    
    /// Quick export to DOT format
    public func exportToDOT() async -> String {
        return await visualizer().export(format: .dot)
    }
    
    /// Quick export to ASCII format
    public func exportToASCII() async -> String {
        return await visualizer().export(format: .ascii)
    }
    
    /// Quick export to JSON format
    public func exportToJSON() async -> String {
        return await visualizer().export(format: .json)
    }
    
    /// Quick export to Mermaid format
    public func exportToMermaid() async -> String {
        return await visualizer().export(format: .mermaid)
    }
}
