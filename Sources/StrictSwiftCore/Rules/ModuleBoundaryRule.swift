import Foundation

/// Enforces exact, configured module-import boundaries.
///
/// A global `forbiddenModules` list applies to every analyzed file. Directed
/// module policies additionally require `sourceModuleMappings`, which prevents
/// the analyzer from guessing an Xcode or SwiftPM module from a folder name.
public final class ModuleBoundaryRule: Rule {
    public var id: String { "module-boundary" }
    public var name: String { "Module Boundary" }
    public var description: String {
        "Enforces configured forbidden modules and directed module import boundaries"
    }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { false }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let globallyForbidden = Set(
            configuration.parameter("forbiddenModules", defaultValue: [String]())
        )
        let sourceMappings = ConfiguredDependencyPolicy.mappings(
            from: configuration.parameter("sourceModuleMappings", defaultValue: [String]())
        )
        let forbiddenEdges = ConfiguredDependencyPolicy.edges(
            from: configuration.parameter("forbiddenModuleDependencies", defaultValue: [String]())
        )
        let sourceModule = ConfiguredDependencyPolicy.mappedPath(
            for: sourceFile.url,
            relativeTo: context.projectRoot,
            mappings: sourceMappings
        )

        var findings: [Violation] = []
        for importedModule in sourceFile.imports {
            let edgeIsForbidden: Bool
            if let sourceModule {
                edgeIsForbidden = forbiddenEdges.contains(
                    ConfiguredDependencyPolicy.Edge(
                        source: sourceModule,
                        destination: importedModule.moduleName
                    )
                )
            } else {
                edgeIsForbidden = false
            }

            guard globallyForbidden.contains(importedModule.moduleName) || edgeIsForbidden else {
                continue
            }

            let message: String
            if edgeIsForbidden, let sourceModule {
                message = "Configured module dependency '\(sourceModule)->\(importedModule.moduleName)' is forbidden"
            } else {
                message = "Import of configured forbidden module '\(importedModule.moduleName)'"
            }

            var builder = ViolationBuilder(
                ruleId: id,
                category: category,
                location: importedModule.location
            )
            .message(message)
            .suggestFix("Remove the import or revise the explicit module policy")
            .severity(configuration.severity)
            .matchedConstruct("import \(importedModule.moduleName)")
            .addSupportingContext(key: "importedModule", value: importedModule.moduleName)

            if let sourceModule {
                builder = builder.addSupportingContext(key: "sourceModule", value: sourceModule)
            }
            findings.append(builder.build())
        }

        if case .integerValue(let maximumImports) = configuration.parameters["maxModuleDependencies"],
           sourceFile.imports.count > maximumImports,
           let firstImport = sourceFile.imports.first {
            findings.append(
                ViolationBuilder(ruleId: id, category: category, location: firstImport.location)
                    .message(
                        "File imports \(sourceFile.imports.count) modules " +
                        "(configured maximum: \(maximumImports))"
                    )
                    .suggestFix("Reduce the explicitly measured module dependencies")
                    .severity(configuration.severity)
                    .matchedConstruct("import \(firstImport.moduleName)")
                    .addSupportingContext(key: "importCount", value: String(sourceFile.imports.count))
                    .addSupportingContext(key: "configuredMaximum", value: String(maximumImports))
                    .build()
            )
        }

        return findings
    }
}
