import Foundation
import SwiftSyntax

/// Measures and reports coupling metrics using GlobalReferenceGraph
///
/// Metrics calculated:
/// - Afferent Coupling (Ca): Number of types that depend on this module/type
/// - Efferent Coupling (Ce): Number of types this module/type depends on
/// - Instability (I): Ce / (Ca + Ce) - ranges from 0 (stable) to 1 (unstable)
///
/// Enable with `useEnhancedRules: true` in strictswift.yml
public final class CouplingMetricsRule: Rule {
    public var id: String { "coupling-metrics" }
    public var name: String { "Coupling Metrics" }
    public var description: String { "Detects types with problematic coupling characteristics" }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { false } // Opt-in via useEnhancedRules

    // Default thresholds (can be overridden via configuration)
    private let defaultMaxAfferentCoupling: Int = 15  // Too many dependents = fragile
    private let defaultMaxEfferentCoupling: Int = 12  // Too many dependencies = unstable
    private let defaultInstabilityThreshold: Double = 0.8  // High instability concern

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard context.configuration.useEnhancedRules else { return [] }

        // Get configuration
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard ruleConfig.enabled else { return [] }
        
        let maxAfferentCoupling = ruleConfig.parameter("maxAfferentCoupling", defaultValue: defaultMaxAfferentCoupling)
        let maxEfferentCoupling = ruleConfig.parameter("maxEfferentCoupling", defaultValue: defaultMaxEfferentCoupling)
        let instabilityThreshold = ruleConfig.parameter("instabilityThreshold", defaultValue: defaultInstabilityThreshold)

        var violations: [Violation] = []
        let graph = context.globalGraph()

        let typeKinds: Set<SymbolKind> = [.class, .struct, .enum, .protocol, .actor]
        for symbol in sourceFile.symbols where typeKinds.contains(symbol.kind) {
            let ownedSymbols = recursivelyOwnedSymbolIDs(of: symbol.id, in: graph)
            let afferent = couplingUnits(
                graph: graph,
                edgeTargets: ownedSymbols.flatMap {
                    graph.getCouplingEdges(for: $0).referencedBy
                },
                excludingOwner: symbol.id,
                typeKinds: typeKinds
            ).count
            let efferent = couplingUnits(
                graph: graph,
                edgeTargets: ownedSymbols.flatMap {
                    graph.getCouplingEdges(for: $0).references
                },
                excludingOwner: symbol.id,
                typeKinds: typeKinds
            ).count
            let total = afferent + efferent
            
            // Calculate instability (Ce / (Ca + Ce))
            let instability: Double = total > 0 ? Double(efferent) / Double(total) : 0.0

            var issues: [String] = []
            
            // Check for problematic coupling patterns
            if afferent > maxAfferentCoupling {
                issues.append("high afferent coupling (\(afferent) dependents) - changes here affect many types")
            }
            
            if efferent > maxEfferentCoupling {
                issues.append("high efferent coupling (\(efferent) dependencies) - fragile to changes in dependencies")
            }
            
            // High instability with high afferent coupling is particularly problematic
            if instability > instabilityThreshold && afferent > 5 {
                issues.append(String(format: "unstable (I=%.2f) with many dependents - violates Stable Dependencies Principle", instability))
            }

            guard !issues.isEmpty else { continue }

            let violation = ViolationBuilder(ruleId: id, category: category, location: symbol.location)
                .message("\(symbol.kind) '\(symbol.name)': \(issues.joined(separator: "; "))")
                .suggestFix("Consider extracting stable abstractions or reducing dependencies")
                .severity(ruleConfig.severity)
                .matchedConstruct("\(symbol.kind.rawValue) \(symbol.qualifiedName)")
                .addSupportingContext(key: "afferentCoupling", value: String(afferent))
                .addSupportingContext(key: "efferentCoupling", value: String(efferent))
                .addSupportingContext(key: "instability", value: String(instability))
                .build()
            violations.append(violation)
        }

        return violations
    }

    private func recursivelyOwnedSymbolIDs(
        of ownerID: SymbolID,
        in graph: GlobalReferenceGraph
    ) -> Set<SymbolID> {
        var result: Set<SymbolID> = [ownerID]
        var pending = [ownerID]

        while let parentID = pending.popLast() {
            for child in graph.directChildren(of: parentID) where result.insert(child.id).inserted {
                pending.append(child.id)
            }
        }

        return result
    }

    private func couplingUnits(
        graph: GlobalReferenceGraph,
        edgeTargets: [SymbolID],
        excludingOwner ownerID: SymbolID,
        typeKinds: Set<SymbolKind>
    ) -> Set<SymbolID> {
        Set(edgeTargets.compactMap { endpointID in
            couplingUnit(
                containing: endpointID,
                graph: graph,
                typeKinds: typeKinds
            )
        }).subtracting([ownerID])
    }

    /// Coupling is measured between owning nominal types. A top-level symbol
    /// remains its own unit because there is no type to roll it into.
    private func couplingUnit(
        containing symbolID: SymbolID,
        graph: GlobalReferenceGraph,
        typeKinds: Set<SymbolKind>
    ) -> SymbolID? {
        guard var symbol = graph.symbol(for: symbolID) else { return nil }
        var nearestTypeID: SymbolID?

        while true {
            if typeKinds.contains(symbol.kind) {
                nearestTypeID = symbol.id
            }
            guard let parentID = symbol.parentID,
                  let parent = graph.symbol(for: parentID) else {
                return nearestTypeID ?? symbolID
            }
            symbol = parent
        }
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}
