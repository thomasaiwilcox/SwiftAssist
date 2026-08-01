import Foundation

/// Detects cycles in an explicitly mapped module import graph.
///
/// Swift source does not reliably encode its owning Xcode module. Requiring
/// `sourceModuleMappings` keeps the result deterministic and avoids guessing
/// module ownership from arbitrary folder or type names.
public final class CircularDependencyGraphRule: Rule {
    public var id: String { "circular-dependency" }
    public var name: String { "Circular Module Dependency" }
    public var description: String {
        "Detects cycles in the configured source-module import graph"
    }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { false }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        // This is a project-graph rule, not a per-file rule. RuleEngine invokes
        // every enabled rule for every file, so elect the first canonical file
        // to build and inspect the graph exactly once. Findings still point at
        // the concrete import that closes each cycle and suppression filtering
        // is performed against that target file by RuleEngine.
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let allSourceFiles = context.allSourceFiles

        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let mappings = ConfiguredDependencyPolicy.mappings(
            from: configuration.parameter("sourceModuleMappings", defaultValue: [String]())
        )
        guard !mappings.isEmpty else { return [] }

        let mappedFiles: [(file: SourceFile, module: String)] = allSourceFiles.compactMap { file in
            ConfiguredDependencyPolicy.mappedPath(
                for: file.url,
                relativeTo: context.projectRoot,
                mappings: mappings
            ).map { (file, $0) }
        }
        let knownModules = Set(mappedFiles.map { $0.module })
        var graph: [String: Set<String>] = [:]
        for mappedFile in mappedFiles {
            let imports = mappedFile.file.imports
                .map(\.moduleName)
                .filter { knownModules.contains($0) && $0 != mappedFile.module }
            graph[mappedFile.module, default: []].formUnion(imports)
        }

        var findings: [Violation] = []
        var reportedEdges = Set<ConfiguredDependencyPolicy.Edge>()
        for mappedFile in mappedFiles {
            let sourceModule = mappedFile.module
            for importedModule in mappedFile.file.imports where knownModules.contains(importedModule.moduleName) {
                guard let returnPath = path(
                    from: importedModule.moduleName,
                    to: sourceModule,
                    graph: graph
                ) else {
                    continue
                }
                let cycle = [sourceModule] + returnPath
                let canonicalCycle = canonicalRotation(of: Array(cycle.dropLast()))
                guard canonicalCycle.count >= 2,
                      canonicalCycle[0] == sourceModule,
                      canonicalCycle[1] == importedModule.moduleName else {
                    continue
                }

                let canonicalFile = mappedFiles
                    .filter { candidate in
                        candidate.module == sourceModule &&
                            candidate.file.imports.contains { $0.moduleName == importedModule.moduleName }
                    }
                    .map { $0.file.url.standardizedFileURL.path }
                    .min()
                guard let canonicalFile,
                      mappedFile.file.url.standardizedFileURL.path == canonicalFile else { continue }

                let reportingEdge = ConfiguredDependencyPolicy.Edge(
                    source: sourceModule,
                    destination: importedModule.moduleName
                )
                guard reportedEdges.insert(reportingEdge).inserted else { continue }

                let renderedCycle = canonicalCycle + [canonicalCycle[0]]

                findings.append(
                    ViolationBuilder(ruleId: id, category: category, location: importedModule.location)
                        .message("Configured module dependency cycle: \(renderedCycle.joined(separator: " -> "))")
                        .suggestFix("Remove at least one import edge from the configured module graph")
                        .severity(configuration.severity)
                        .matchedConstruct("import \(importedModule.moduleName)")
                        .addSupportingContext(key: "cycle", value: renderedCycle.joined(separator: "->"))
                        .build()
                )
            }
        }
        return findings
    }

    private func canonicalRotation(of cycle: [String]) -> [String] {
        guard !cycle.isEmpty else { return [] }
        return cycle.indices
            .map { index in Array(cycle[index...]) + Array(cycle[..<index]) }
            .min { lhs, rhs in
                lhs.joined(separator: "\u{0}") < rhs.joined(separator: "\u{0}")
            } ?? cycle
    }

    private func path(
        from start: String,
        to destination: String,
        graph: [String: Set<String>]
    ) -> [String]? {
        var visited = Set<String>()

        func visit(_ module: String, currentPath: [String]) -> [String]? {
            guard visited.insert(module).inserted else { return nil }
            let nextPath = currentPath + [module]
            if module == destination { return nextPath }

            for dependency in graph[module, default: []].sorted() {
                if let result = visit(dependency, currentPath: nextPath) {
                    return result
                }
            }
            return nil
        }

        return visit(start, currentPath: [])
    }
}
