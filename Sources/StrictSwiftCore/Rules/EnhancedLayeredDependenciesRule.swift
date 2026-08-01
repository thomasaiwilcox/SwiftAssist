import Foundation

/// Enforces explicitly configured layer edges.
///
/// No layer is inferred from type names. A file participates only when a
/// `sourceLayerMappings` entry maps its path and an imported module is mapped
/// by `moduleLayerMappings`.
public final class EnhancedLayeredDependenciesRule: Rule {
    public var id: String { "layered-dependencies" }
    public var name: String { "Layered Dependencies" }
    public var description: String {
        "Enforces configured forbidden dependencies between explicitly mapped layers"
    }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { false }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let sourceMappings = ConfiguredDependencyPolicy.mappings(
            from: configuration.parameter("sourceLayerMappings", defaultValue: [String]())
        )
        let moduleMappings = ConfiguredDependencyPolicy.mappings(
            from: configuration.parameter("moduleLayerMappings", defaultValue: [String]())
        )
        let forbiddenEdges = ConfiguredDependencyPolicy.edges(
            from: configuration.parameter("forbiddenLayerDependencies", defaultValue: [String]())
        )

        guard !sourceMappings.isEmpty, !moduleMappings.isEmpty, !forbiddenEdges.isEmpty,
              let sourceLayer = ConfiguredDependencyPolicy.mappedPath(
                for: sourceFile.url,
                relativeTo: context.projectRoot,
                mappings: sourceMappings
              ) else {
            return []
        }

        return sourceFile.imports.compactMap { importedModule in
            guard let destinationLayer = ConfiguredDependencyPolicy.mappedModule(
                importedModule.moduleName,
                mappings: moduleMappings
            ) else {
                return nil
            }
            let edge = ConfiguredDependencyPolicy.Edge(
                source: sourceLayer,
                destination: destinationLayer
            )
            guard forbiddenEdges.contains(edge) else { return nil }

            return ViolationBuilder(ruleId: id, category: category, location: importedModule.location)
                .message("Configured layer dependency '\(sourceLayer)->\(destinationLayer)' is forbidden")
                .suggestFix("Remove the import or revise the explicit layer policy")
                .severity(configuration.severity)
                .matchedConstruct("import \(importedModule.moduleName)")
                .addSupportingContext(key: "sourceLayer", value: sourceLayer)
                .addSupportingContext(key: "destinationLayer", value: destinationLayer)
                .addSupportingContext(key: "importedModule", value: importedModule.moduleName)
                .build()
        }
    }
}
