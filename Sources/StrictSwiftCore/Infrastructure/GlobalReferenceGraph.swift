import Foundation

// MARK: - Conditional Conformance Types

/// Represents a requirement in a where clause for conditional conformance
public enum WhereRequirement: Hashable, Codable, Sendable {
    /// Type parameter must conform to a protocol (e.g., `Element: Equatable`)
    case conformance(typeParam: String, protocolName: String)
    /// Type parameter must be same as concrete type (e.g., `Element == Int`)
    case sameType(typeParam: String, concreteType: String)
}
/// Represents a conditional conformance with its where clause requirements
public struct ConditionalConformance: Hashable, Codable, Sendable {
    /// The type that conditionally conforms
    public let conformingTypeID: SymbolID
    /// The protocol being conformed to
    public let protocolName: String
    /// The requirements that must be satisfied
    public let requirements: [WhereRequirement]
    /// Location of the extension declaring this conformance
    public let location: Location

    public init(
        conformingTypeID: SymbolID,
        protocolName: String,
        requirements: [WhereRequirement],
        location: Location
    ) {
        self.conformingTypeID = conformingTypeID
        self.protocolName = protocolName
        self.requirements = requirements
        self.location = location
    }
}

// MARK: - Global Reference Graph

/// A graph structure linking symbol definitions to their references across the entire codebase.
/// Used for dead code detection by enabling reachability analysis from entry points.
///
/// cohesive-type: all indexes form one graph snapshot and share a lock so cross-index updates stay atomic.
///
/// SAFETY: @unchecked Sendable is safe because all mutable state is protected by NSLock.
public final class GlobalReferenceGraph: @unchecked Sendable {
    // Internal solely so the cohesive same-module extensions can share one
    // lock-guarded state. Other types must use the graph's public operations.
    let lock = NSLock()

    // MARK: - Symbol Indexes

    /// Primary index: SymbolID → Symbol for O(1) lookup
    var symbolsByID: [SymbolID: Symbol] = [:]

    /// Name-based index for resolution: simple name → [SymbolID]
    /// One name can map to multiple symbols (e.g., multiple types named "Config")
    var symbolsByName: [String: [SymbolID]] = [:]

    /// Qualified name index for precise lookups: qualified name → [SymbolID]
    /// Handles overloads at same qualified name (different locationHash)
    var symbolsByQualifiedName: [String: [SymbolID]] = [:]

    /// File-based index for incremental updates: file URL → [SymbolID]
    var symbolsByFile: [URL: Set<SymbolID>] = [:]

    /// Parsed files retained so an incremental declaration change can
    /// deterministically re-resolve references contributed by unchanged files.
    var sourceFilesByURL: [URL: SourceFile] = [:]

    /// Direct containment index: parent symbol → child symbols.
    ///
    /// Whole-project rules frequently need a type's direct members. Keeping
    /// this index avoids rescanning every symbol for every visited type.
    var childrenByParent: [SymbolID: Set<SymbolID>] = [:]

    // MARK: - Reference Edges

    /// Incoming edges: target symbol → set of symbols that reference it
    var referencedBy: [SymbolID: Set<SymbolID>] = [:]

    /// Outgoing edges: source symbol → set of symbols it references
    var references: [SymbolID: Set<SymbolID>] = [:]

    /// Incoming edges for references with one lexical source and one resolved target.
    ///
    /// The primary edge indexes deliberately retain every plausible candidate for
    /// conservative reachability analysis. Metrics must not interpret that fanout
    /// as exact coupling evidence, so they consume this narrower view instead.
    var uniquelyResolvedReferencedBy: [SymbolID: Set<SymbolID>] = [:]

    /// Outgoing edges for references with one lexical source and one resolved target.
    var uniquelyResolvedReferences: [SymbolID: Set<SymbolID>] = [:]

    /// Incoming edges whose syntax shape is stable enough to support coupling metrics.
    ///
    /// A uniquely named bare identifier is not sufficient evidence: adding an
    /// unrelated declaration with the same member name would otherwise change
    /// the reported architecture. This index retains only explicit edges, type
    /// relationships, semantically resolved references, and member references
    /// whose base matches the target's owning type.
    var couplingReferencedBy: [SymbolID: Set<SymbolID>] = [:]

    /// Outgoing counterpart to `couplingReferencedBy`.
    var couplingReferences: [SymbolID: Set<SymbolID>] = [:]

    /// File-based reference tracking for incremental updates
    var referencesByFile: [URL: [SymbolReference]] = [:]

    /// Resolved reference occurrences, independent of whether their enclosing
    /// syntax scope could be represented as a graph source node. This global
    /// set intentionally keeps only positive evidence: an incremental removal
    /// can retain a stale "referenced" bit until the next full graph rebuild,
    /// which may hide advice but cannot manufacture a false unused candidate.
    /// Avoiding per-file target sets is important because conservative name
    /// resolution can otherwise duplicate millions of SymbolIDs.
    var staticallyReferencedSymbols: Set<SymbolID> = []

    // MARK: - Protocol Conformance

    /// Protocol method → implementing methods in conforming types
    var protocolImplementations: [SymbolID: Set<SymbolID>] = [:]

    /// Type → protocols it implements (by SymbolID for protocols in codebase)
    var implementsProtocol: [SymbolID: Set<SymbolID>] = [:]

    /// Type → protocol names it conforms to (for stdlib/external protocols)
    var conformsToProtocolName: [SymbolID: Set<String>] = [:]

    // MARK: - Associated Types

    /// Conforming type → [associated type name → concrete type SymbolID]
    var associatedTypeBindings: [SymbolID: [String: SymbolID]] = [:]

    // MARK: - Conditional Conformance

    /// Type → conditional conformances declared via extensions
    var conditionalConformances: [SymbolID: [ConditionalConformance]] = [:]

    // MARK: - Sendable Conformance Cache

    /// Cache for Sendable conformance checks (performance optimization)
    var sendableConformanceCache: [SymbolID: Bool] = [:]

    // MARK: - Diagnostics

    /// References that could not be resolved to any symbol
    var _unresolvedReferences: [SymbolReference] = []

    public var unresolvedReferences: [SymbolReference] {
        lock.lock()
        defer { lock.unlock() }
        return _unresolvedReferences
    }

    // MARK: - Statistics

    public var symbolCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return symbolsByID.count
    }

    public var edgeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return references.values.reduce(0) { $0 + $1.count }
    }

    /// Get all symbols in the graph
    public func allSymbols() -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }
        return Array(symbolsByID.values)
    }

    /// Whether any analyzed syntax occurrence resolved to this symbol.
    ///
    /// This is deliberately separate from incoming graph edges. An occurrence
    /// inside a local function or closure may not have a registered source
    /// symbol, but it still disproves the narrow claim that a declaration has
    /// no static references.
    public func hasStaticReference(to symbolID: SymbolID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return staticallyReferencedSymbols.contains(symbolID)
    }

    public init() {}

    // MARK: - Symbol Registration

    /// Register a symbol in all indexes
    public func registerSymbol(_ symbol: Symbol) {
        lock.lock()
        defer { lock.unlock() }

        if symbolsByID[symbol.id] != nil {
            removeSymbolFromIndexesLocked(symbol.id, preservingChildren: true)
        }
        sendableConformanceCache.removeValue(forKey: symbol.id)

        // Primary index
        symbolsByID[symbol.id] = symbol

        // Name index
        symbolsByName[symbol.name, default: []].append(symbol.id)

        // Qualified name index
        symbolsByQualifiedName[symbol.qualifiedName, default: []].append(symbol.id)

        // File index
        symbolsByFile[symbol.location.file, default: []].insert(symbol.id)

        // Direct containment index
        if let parentID = symbol.parentID {
            childrenByParent[parentID, default: []].insert(symbol.id)
        }
    }

    /// Look up a symbol by its ID
    public func symbol(for id: SymbolID) -> Symbol? {
        lock.lock()
        defer { lock.unlock() }
        return symbolsByID[id]
    }

    /// Find all symbols with a given simple name
    public func symbols(named name: String) -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }
        guard let ids = symbolsByName[name] else { return [] }
        return ids.compactMap { symbolsByID[$0] }
    }

    /// Find all symbols with a given qualified name
    public func symbols(qualifiedName: String) -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }
        guard let ids = symbolsByQualifiedName[qualifiedName] else { return [] }
        return ids.compactMap { symbolsByID[$0] }
    }

    /// Get all symbols within a scope (matching qualified name prefix)
    public func symbolsInScope(_ scope: String) -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }

        let prefix = scope.isEmpty ? "" : scope + "."
        return symbolsByID.values.filter { symbol in
            scope.isEmpty || symbol.qualifiedName.hasPrefix(prefix) || symbol.qualifiedName == scope
        }
    }

    /// Get the direct children of a symbol in O(number-of-children).
    public func directChildren(of parentID: SymbolID) -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }
        guard let childIDs = childrenByParent[parentID] else { return [] }
        return childIDs.compactMap { symbolsByID[$0] }
    }

    /// Get all symbols from a specific file
    public func symbols(inFile url: URL) -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }
        guard let ids = symbolsByFile[url] else { return [] }
        return ids.compactMap { symbolsByID[$0] }
    }

    // MARK: - Edge Management

    /// Add an explicit reference edge from source to target.
    ///
    /// Callers supplying concrete symbol IDs have already resolved both endpoints,
    /// so an explicit edge is also available to precision-sensitive graph clients.
    public func addEdge(from source: SymbolID, to target: SymbolID) {
        lock.lock()
        defer { lock.unlock() }

        recordEdgeLocked(
            from: source,
            to: target,
            isUniquelyResolved: true,
            isCouplingEvidence: true
        )
    }

    /// Record an edge while the graph lock is held.
    func recordEdgeLocked(
        from source: SymbolID,
        to target: SymbolID,
        isUniquelyResolved: Bool,
        isCouplingEvidence: Bool
    ) {
        references[source, default: []].insert(target)
        referencedBy[target, default: []].insert(source)

        if isUniquelyResolved {
            uniquelyResolvedReferences[source, default: []].insert(target)
            uniquelyResolvedReferencedBy[target, default: []].insert(source)
        }

        if isUniquelyResolved && isCouplingEvidence {
            couplingReferences[source, default: []].insert(target)
            couplingReferencedBy[target, default: []].insert(source)
        }
    }

    /// Get all symbols that reference the given symbol
    public func getReferencedBy(_ symbolID: SymbolID) -> Set<SymbolID> {
        lock.lock()
        defer { lock.unlock() }
        return referencedBy[symbolID] ?? []
    }

    /// Get all symbols that the given symbol references
    public func getReferences(_ symbolID: SymbolID) -> Set<SymbolID> {
        lock.lock()
        defer { lock.unlock() }
        return references[symbolID] ?? []
    }

    /// Get incoming edges whose syntax resolution had one source and one target.
    ///
    /// This is stronger than the conservative graph but remains syntax-derived
    /// evidence rather than a claim of compiler-proven completeness.
    public func getUniquelyResolvedReferencedBy(_ symbolID: SymbolID) -> Set<SymbolID> {
        lock.lock()
        defer { lock.unlock() }
        return uniquelyResolvedReferencedBy[symbolID] ?? []
    }

    /// Get outgoing edges whose syntax resolution had one source and one target.
    public func getUniquelyResolvedReferences(_ symbolID: SymbolID) -> Set<SymbolID> {
        lock.lock()
        defer { lock.unlock() }
        return uniquelyResolvedReferences[symbolID] ?? []
    }

    /// Get both directions of the edges supported by stable coupling evidence.
    public func getCouplingEdges(
        for symbolID: SymbolID
    ) -> (referencedBy: Set<SymbolID>, references: Set<SymbolID>) {
        lock.lock()
        defer { lock.unlock() }
        return (
            referencedBy: couplingReferencedBy[symbolID] ?? [],
            references: couplingReferences[symbolID] ?? []
        )
    }

    // MARK: - Protocol Conformance

    /// Record that a type implements a protocol
    public func addProtocolConformance(type typeID: SymbolID, protocol protocolID: SymbolID) {
        lock.lock()
        defer { lock.unlock() }
        implementsProtocol[typeID, default: []].insert(protocolID)
        sendableConformanceCache.removeValue(forKey: typeID)
    }

    /// Record that a type conforms to a protocol by name (for stdlib/external protocols)
    public func addProtocolConformanceByName(type typeID: SymbolID, protocolName: String) {
        lock.lock()
        defer { lock.unlock() }
        conformsToProtocolName[typeID, default: []].insert(protocolName)
        sendableConformanceCache.removeValue(forKey: typeID)
    }

    /// Record that a method implements a protocol requirement
    public func addProtocolImplementation(
        protocolMethod: SymbolID,
        implementingMethod: SymbolID
    ) {
        lock.lock()
        defer { lock.unlock() }
        protocolImplementations[protocolMethod, default: []].insert(implementingMethod)
    }

    /// Get all protocols a type conforms to
    public func getConformedProtocols(_ typeID: SymbolID) -> Set<SymbolID> {
        lock.lock()
        defer { lock.unlock() }
        return implementsProtocol[typeID] ?? []
    }

    /// Get all protocol names a type conforms to (including stdlib/external protocols)
    public func getConformedProtocolNames(_ typeID: SymbolID) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return conformsToProtocolName[typeID] ?? []
    }

    /// Get all methods that implement a protocol requirement
    public func getImplementingMethods(_ protocolMethodID: SymbolID) -> Set<SymbolID> {
        lock.lock()
        defer { lock.unlock() }
        return protocolImplementations[protocolMethodID] ?? []
    }

    /// Get all requirements (methods, properties) of a protocol
    public func getProtocolRequirements(_ protocolID: SymbolID) -> [Symbol] {
        lock.lock()
        defer { lock.unlock() }
        guard let childIDs = childrenByParent[protocolID] else { return [] }
        return childIDs.compactMap { symbolsByID[$0] }
    }

    /// Check whether syntax-indexed evidence records Sendable conformance.
    /// Results are cached for performance
    public func conformsToSendable(_ typeID: SymbolID) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        // Check cache first
        if let cached = sendableConformanceCache[typeID] {
            return cached
        }

        // Check direct Sendable conformance by name
        if let protocolNames = conformsToProtocolName[typeID],
           protocolNames.contains("Sendable") {
            sendableConformanceCache[typeID] = true
            return true
        }

        // Check if any conformed protocol is Sendable
        if let conformedProtocols = implementsProtocol[typeID] {
            for protocolID in conformedProtocols {
                if let protocolSymbol = symbolsByID[protocolID],
                   protocolSymbol.name == "Sendable" {
                    sendableConformanceCache[typeID] = true
                    return true
                }
            }
        }

        // Structs and enums with all Sendable members are implicitly Sendable
        // This is a simplification - full check would analyze all stored properties
        if let symbol = symbolsByID[typeID],
           (symbol.kind == .struct || symbol.kind == .enum) {
            // Check if explicitly marked @unchecked Sendable
            if symbol.attributes.contains(where: { $0.name == "unchecked" }) {
                sendableConformanceCache[typeID] = true
                return true
            }
        }

        sendableConformanceCache[typeID] = false
        return false
    }

    // MARK: - Associated Types

    /// Record an associated type binding for a conforming type
    public func addAssociatedTypeBinding(
        conformingType: SymbolID,
        associatedTypeName: String,
        concreteType: SymbolID
    ) {
        lock.lock()
        defer { lock.unlock() }
        associatedTypeBindings[conformingType, default: [:]][associatedTypeName] = concreteType
    }

    /// Get the concrete type bound to an associated type for a conforming type
    public func getAssociatedTypeBinding(
        _ conformingType: SymbolID,
        associatedType: String
    ) -> SymbolID? {
        lock.lock()
        defer { lock.unlock() }
        return associatedTypeBindings[conformingType]?[associatedType]
    }

    // MARK: - Conditional Conformance

    /// Add a conditional conformance for a type
    public func addConditionalConformance(_ conformance: ConditionalConformance) {
        lock.lock()
        defer { lock.unlock() }
        conditionalConformances[conformance.conformingTypeID, default: []].append(conformance)
    }

    /// Get all conditional conformances for a type
    public func getConditionalConformances(_ typeID: SymbolID) -> [ConditionalConformance] {
        lock.lock()
        defer { lock.unlock() }
        return conditionalConformances[typeID] ?? []
    }

}
