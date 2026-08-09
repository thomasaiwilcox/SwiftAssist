import Foundation

extension RecompositionPlanner {
    static func isOperatorOrPrecedenceGroup(
        _ item: SourceDocumentInventory.Item
    ) -> Bool {
        switch item.kind {
        case .operatorDeclaration, .precedenceGroupDeclaration:
            return true
        default:
            return false
        }
    }

    static func isTopLevelExecutableStatement(
        _ item: SourceDocumentInventory.Item
    ) -> Bool {
        if case .other = item.kind { return true }
        return false
    }

    static func isExactExtensionFragment(
        _ inventory: SourceDocumentInventory,
        owner: String
    ) -> Bool {
        let movable = inventory.movableItems
        guard !movable.isEmpty else { return false }
        return movable.allSatisfy {
            guard case .extensionDeclaration(let facts) = $0.kind else { return false }
            return facts.owner == owner &&
                !facts.hasConformance &&
                !facts.hasGenericWhereClause &&
                !facts.hasConditionalCompilation
        }
    }

    static func isOwnerExtensionFragment(
        _ inventory: SourceDocumentInventory,
        owner: String
    ) -> Bool {
        let movable = inventory.movableItems
        guard !movable.isEmpty else { return false }
        return movable.allSatisfy {
            guard case .extensionDeclaration(let facts) = $0.kind else { return false }
            return facts.owner == owner
        }
    }

    static func isUpperCamelIdentifier(_ value: String) -> Bool {
        guard value.first?.isUppercase == true else { return false }
        return value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    static func hasPrivateCollision(_ inventories: [SourceDocumentInventory]) -> Bool {
        var observed = Set<String>()
        for inventory in inventories {
            for key in inventory.privateSymbolKeys where !observed.insert(key).inserted {
                return true
            }
        }
        return false
    }

    static func hasTopLevelCollision(
        _ inventories: [SourceDocumentInventory]
    ) -> Bool {
        var observed = Set<String>()
        for inventory in inventories {
            for name in inventory.topLevelDeclaredNames {
                if !observed.insert(name).inserted {
                    return true
                }
            }
        }
        return false
    }

    static func stableFamilyID(
        target: String,
        owner: String,
        destination: String
    ) -> String {
        let identity = "\(target)|\(owner)|\(destination)"
        let hash = String(SHA256Digest.hexDigest(identity).prefix(16))
        let ownerSlug = owner.lowercased().map {
            $0.isLetter || $0.isNumber ? String($0) : "-"
        }.joined().split(separator: "-").joined(separator: "-")
        return "\(ownerSlug)-\(hash)"
    }

    static func candidateOrder(
        _ lhs: RecompositionCandidate,
        _ rhs: RecompositionCandidate
    ) -> Bool {
        if lhs.destination != rhs.destination { return lhs.destination < rhs.destination }
        return lhs.owner < rhs.owner
    }

    static func provenanceRank(_ provenance: RecompositionTopologyProvenance) -> Int {
        switch provenance {
        case .explicitTarget: return 5
        case .projectEvidence: return 4
        case .swiftPM: return 3
        case .configured: return 2
        case .conventional: return 1
        }
    }

    static func moduleName(
        for inventory: SourceDocumentInventory,
        fallback: String
    ) -> String {
        let module = inventory.sourceFile.moduleName
        return module == "Unknown" || module.isEmpty ? fallback : module
    }

    static func upperCamelTokens(_ value: String) -> [String] {
        guard !value.isEmpty else { return [] }
        var tokens: [String] = []
        var current = ""
        for character in value {
            if character.isUppercase, !current.isEmpty {
                tokens.append(current)
                current = String(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}

struct FilenamePrefixTrie {
    private final class Node {
        var children: [Character: Node] = [:]
        var terminal: String?
    }

    private let root = Node()

    init(values: [String]) {
        for value in values {
            var node = root
            for character in value {
                if let existing = node.children[character] {
                    node = existing
                } else {
                    let created = Node()
                    node.children[character] = created
                    node = created
                }
            }
            node.terminal = value
        }
    }

    func longestPrefix(of value: String) -> String? {
        var node = root
        var result: String?
        for character in value {
            guard let next = node.children[character] else { break }
            node = next
            if let terminal = node.terminal {
                result = terminal
            }
        }
        guard let result,
              value == result || value.dropFirst(result.count).first?.isUppercase == true else {
            return nil
        }
        return result
    }

    func longestProperPrefix(of value: String) -> String? {
        var node = root
        var result: String?
        for character in value {
            guard let next = node.children[character] else { break }
            node = next
            if let terminal = node.terminal, terminal != value {
                result = terminal
            }
        }
        guard let result,
              value.dropFirst(result.count).first?.isUppercase == true else {
            return nil
        }
        return result
    }
}
