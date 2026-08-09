import Foundation

/// Parsing and matching for explicit module/layer policies.
///
/// The accepted forms are intentionally small and deterministic:
/// - mappings: `pattern=name`
/// - directed edges: `source->destination`
///
/// Configuration validation rejects malformed entries before analysis starts.
enum ConfiguredDependencyPolicy {
    struct Mapping: Hashable, Sendable {
        let pattern: String
        let name: String
    }

    struct Edge: Hashable, Sendable {
        let source: String
        let destination: String
    }

    static func mappings(from values: [String]) -> [Mapping] {
        values.compactMap { value in
            guard let separator = value.firstIndex(of: "=") else { return nil }
            let pattern = String(value[..<separator]).trimmingCharacters(in: .whitespaces)
            let name = String(value[value.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty, !name.isEmpty else { return nil }
            return Mapping(pattern: pattern, name: name)
        }
    }

    static func edges(from values: [String]) -> Set<Edge> {
        Set(values.compactMap { value in
            guard let separator = value.range(of: "->") else { return nil }
            let source = String(value[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
            let destination = String(value[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !source.isEmpty, !destination.isEmpty else { return nil }
            return Edge(source: source, destination: destination)
        })
    }

    static func mappedPath(
        for file: URL,
        relativeTo projectRoot: URL,
        mappings: [Mapping]
    ) -> String? {
        let absolutePath = file.standardizedFileURL.path
        let rootPath = projectRoot.standardizedFileURL.path
        let relativePath: String
        if absolutePath == rootPath {
            relativePath = ""
        } else if absolutePath.hasPrefix(rootPath + "/") {
            relativePath = String(absolutePath.dropFirst(rootPath.count + 1))
        } else {
            relativePath = absolutePath
        }

        return mappings.first { mapping in
            glob(mapping.pattern, matches: relativePath) || glob(mapping.pattern, matches: absolutePath)
        }?.name
    }

    static func mappedModule(_ module: String, mappings: [Mapping]) -> String? {
        mappings.first { glob($0.pattern, matches: module) }?.name
    }

    static func matches(pattern: String, candidate: String) -> Bool {
        glob(pattern, matches: candidate)
    }

    static func isValidMapping(_ value: String) -> Bool {
        guard value.filter({ $0 == "=" }).count == 1,
              let separator = value.firstIndex(of: "=")
        else {
            return false
        }
        return !value[..<separator].trimmingCharacters(in: .whitespaces).isEmpty &&
            !value[value.index(after: separator)...].trimmingCharacters(in: .whitespaces).isEmpty
    }

    static func isValidEdge(_ value: String) -> Bool {
        guard value.components(separatedBy: "->").count == 2,
              let separator = value.range(of: "->")
        else {
            return false
        }
        return !value[..<separator.lowerBound].trimmingCharacters(in: .whitespaces).isEmpty &&
            !value[separator.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func glob(_ pattern: String, matches candidate: String) -> Bool {
        var expressionFragments = ["^"]
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let character = pattern[index]
            if character == "*" {
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    let afterGlobstar = pattern.index(after: next)
                    if afterGlobstar < pattern.endIndex, pattern[afterGlobstar] == "/" {
                        // `**/` spans zero or more complete path components.
                        expressionFragments.append("(?:.*/)?")
                        index = pattern.index(after: afterGlobstar)
                    } else {
                        expressionFragments.append(".*")
                        index = afterGlobstar
                    }
                } else {
                    expressionFragments.append("[^/]*")
                    index = next
                }
            } else if character == "?" {
                expressionFragments.append("[^/]")
                index = pattern.index(after: index)
            } else {
                expressionFragments.append(
                    NSRegularExpression.escapedPattern(for: String(character))
                )
                index = pattern.index(after: index)
            }
        }
        expressionFragments.append("$")

        let expression = expressionFragments.joined()
        guard let regularExpression = try? NSRegularExpression(pattern: expression) else {
            return false
        }
        let range = NSRange(candidate.startIndex ..< candidate.endIndex, in: candidate)
        return regularExpression.firstMatch(in: candidate, range: range) != nil
    }
}
