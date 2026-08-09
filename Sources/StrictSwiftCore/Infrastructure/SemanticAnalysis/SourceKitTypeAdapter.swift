import Foundation

/// Converts SourceKit cursor and index facts into SwiftAssist semantic types.
/// The adapter is stateless so actor-owned query accounting, caching, and
/// degradation remain in `SemanticTypeResolver`.
enum SourceKitTypeAdapter {
    typealias ReferenceLocation = SemanticTypeResolver.ReferenceLocation
    typealias ResolvedType = SemanticTypeResolver.ResolvedType

    static func resolvedType(
        from info: SourceKitClient.CursorInfo,
        fallbackIdentifier: String
    ) -> ResolvedType {
        ResolvedType(
            fullyQualifiedName: info.typeName ?? info.usr ?? fallbackIdentifier,
            moduleName: info.moduleName,
            declarationUSR: info.usr,
            declarationName: info.name,
            declarationText: info.declaration,
            isInternal: info.isInternal,
            kind: typeKind(from: info.kind),
            confidence: 1.0,
            source: .sourceKit
        )
    }

    static func resolvedType(
        from reference: SourceKitIndexReference
    ) -> ResolvedType {
        let symbolKind = SourceKitClient.CursorInfo.SymbolKind(rawValue: reference.kind)
        let name = indexedBaseName(reference.name)
        return ResolvedType(
            fullyQualifiedName: name,
            simpleName: name,
            declarationUSR: reference.usr,
            declarationName: reference.name,
            isInternal: false,
            kind: typeKind(from: symbolKind),
            confidence: 1.0,
            source: .sourceKit
        )
    }

    static func matchIndexedReferences(
        _ references: [SourceKitIndexReference],
        to locations: [ReferenceLocation]
    ) -> [ReferenceLocation: SourceKitIndexReference] {
        struct Key: Hashable {
            let line: Int
            let name: String
        }

        let byLineAndName = Dictionary(grouping: references) {
            Key(line: $0.line, name: indexedBaseName($0.name))
        }
        var matches: [ReferenceLocation: SourceKitIndexReference] = [:]
        for location in locations {
            let key = Key(line: location.line, name: indexedBaseName(location.identifier))
            guard let candidates = byLineAndName[key], !candidates.isEmpty else {
                continue
            }
            let minimumDistance = candidates.lazy
                .map { abs($0.column - location.column) }
                .min() ?? .max
            let nearest = candidates.filter {
                abs($0.column - location.column) == minimumDistance
            }
            guard Set(nearest.map(\.usr)).count == 1 else {
                continue
            }
            matches[location] = nearest.min {
                if $0.column != $1.column { return $0.column < $1.column }
                if $0.kind != $1.kind { return $0.kind < $1.kind }
                return $0.usr < $1.usr
            }
        }
        return matches
    }

    private static func indexedBaseName(_ name: String) -> String {
        guard let openingParenthesis = name.firstIndex(of: "(") else {
            return name
        }
        return String(name[..<openingParenthesis])
    }

    private static func typeKind(
        from kind: SourceKitClient.CursorInfo.SymbolKind?
    ) -> ResolvedType.TypeKind {
        switch kind {
        case .class: return .class
        case .struct: return .struct
        case .enum: return .enum
        case .protocol: return .protocol
        case .function, .method, .staticMethod, .classMethod, .initializer:
            return .function
        case .property, .staticProperty, .classProperty, .globalVariable,
             .localVariable, .parameter:
            return .property
        default: return .unknown
        }
    }
}
