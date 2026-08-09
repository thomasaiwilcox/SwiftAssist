import Foundation

// MARK: - Analyzer

private struct DeadCodeSymbolClassification {
    var entryPoints: [Symbol] = []
    var ignored: [Symbol] = []
    var reachabilityRoots: [SymbolID] = []
}

private struct SynthesizedMemberPolicy: Sendable {
    let namesByKind: [SymbolKind: Set<String>]
    let allMembersOfKinds: Set<SymbolKind>
    let includesCodingKeyCases: Bool

    init(
        namesByKind: [SymbolKind: Set<String>] = [:],
        allMembersOfKinds: Set<SymbolKind> = [],
        includesCodingKeyCases: Bool = false
    ) {
        self.namesByKind = namesByKind
        self.allMembersOfKinds = allMembersOfKinds
        self.includesCodingKeyCases = includesCodingKeyCases
    }

    func includes(_ symbol: Symbol) -> Bool {
        allMembersOfKinds.contains(symbol.kind) ||
            namesByKind[symbol.kind]?.contains(symbol.name) == true
    }
}

/// Analyzes code reachability to detect dead (unused) code
public final class DeadCodeAnalyzer: Sendable {
    private static let synthesizedMemberPolicies: [String: SynthesizedMemberPolicy] = [
        "Codable": SynthesizedMemberPolicy(
            namesByKind: [
                .enum: ["CodingKeys"],
                .function: ["encode"],
                .initializer: ["init"]
            ],
            allMembersOfKinds: [.variable],
            includesCodingKeyCases: true
        ),
        "Encodable": SynthesizedMemberPolicy(
            namesByKind: [
                .enum: ["CodingKeys"],
                .function: ["encode"]
            ],
            allMembersOfKinds: [.variable],
            includesCodingKeyCases: true
        ),
        "Decodable": SynthesizedMemberPolicy(
            namesByKind: [
                .enum: ["CodingKeys"],
                .initializer: ["init"]
            ],
            allMembersOfKinds: [.variable],
            includesCodingKeyCases: true
        ),
        "Hashable": SynthesizedMemberPolicy(
            namesByKind: [.function: ["==", "hash"]]
        ),
        "Equatable": SynthesizedMemberPolicy(
            namesByKind: [.function: ["=="]]
        ),
        "CaseIterable": SynthesizedMemberPolicy(
            namesByKind: [.variable: ["allCases"]],
            allMembersOfKinds: [.case]
        ),
        "RawRepresentable": SynthesizedMemberPolicy(
            namesByKind: [
                .variable: ["rawValue"],
                .initializer: ["init"]
            ]
        )
    ]

    private let graph: GlobalReferenceGraph
    private let configuration: DeadCodeConfiguration
    private let testSourcePaths: Set<String>

    // strictswift:ignore large-value-type -- Config only passed at initialization, not in hot path
    public init(
        graph: GlobalReferenceGraph,
        configuration: DeadCodeConfiguration = .libraryDefault,
        testSourcePaths: Set<String> = []
    ) {
        self.graph = graph
        self.configuration = configuration
        self.testSourcePaths = testSourcePaths
    }

    /// Perform dead code analysis
    public func analyze() -> DeadCodeResult {
        let startTime = Date()
        let allSymbols = graph.allSymbols()
        let classification = classify(allSymbols)
        let liveSymbols = traceReachability(
            from: classification.reachabilityRoots,
            reservingCapacity: allSymbols.count
        )
        return makeResult(
            allSymbols: allSymbols,
            classification: classification,
            liveSymbols: liveSymbols,
            elapsedMilliseconds: Date().timeIntervalSince(startTime) * 1000
        )
    }

    private func classify(_ allSymbols: [Symbol]) -> DeadCodeSymbolClassification {
        var classification = DeadCodeSymbolClassification()
        for symbol in allSymbols {
            if shouldIgnore(symbol) {
                classification.ignored.append(symbol)
                if symbol.kind == .function && configuration.ignoredMethodNames.contains(symbol.name) {
                    classification.reachabilityRoots.append(symbol.id)
                }
            } else if isEntryPoint(symbol) {
                classification.entryPoints.append(symbol)
                classification.reachabilityRoots.append(symbol.id)
            }
        }
        return classification
    }

    private func traceReachability(
        from roots: [SymbolID],
        reservingCapacity capacity: Int
    ) -> Set<SymbolID> {
        var visited = Set<SymbolID>()
        var scheduled = Set<SymbolID>()
        var queue: [SymbolID] = []
        queue.reserveCapacity(capacity)
        for symbolID in roots {
            enqueue(symbolID, visited: visited, scheduled: &scheduled, queue: &queue)
        }
        var queueIndex = 0
        while queueIndex < queue.count {
            let current = queue[queueIndex]
            queueIndex += 1
            guard visited.insert(current).inserted else { continue }

            for referenced in graph.getReferences(current) {
                enqueue(referenced, visited: visited, scheduled: &scheduled, queue: &queue)
            }
            markChildrenLive(
                of: current,
                visited: visited,
                scheduled: &scheduled,
                queue: &queue
            )
            markProtocolImplementationsLive(
                for: current,
                visited: visited,
                scheduled: &scheduled,
                queue: &queue
            )
            markSynthesizedMembersLive(
                for: current,
                visited: visited,
                scheduled: &scheduled,
                queue: &queue
            )
        }
        return visited
    }

    private func makeResult(
        allSymbols: [Symbol],
        classification: DeadCodeSymbolClassification,
        liveSymbols: Set<SymbolID>,
        elapsedMilliseconds: Double
    ) -> DeadCodeResult {
        let ignoredIDs = Set(classification.ignored.map(\.id))
        var deadSymbols: [DeadSymbolInfo] = []
        var highConfidenceCount = 0
        var mediumConfidenceCount = 0
        var lowConfidenceCount = 0
        var kindCounts: [String: Int] = [:]
        for symbol in allSymbols where
            !liveSymbols.contains(symbol.id) && !ignoredIDs.contains(symbol.id) {
            let confidence = calculateConfidence(for: symbol)
            deadSymbols.append(DeadSymbolInfo(symbol: symbol, confidence: confidence))
            kindCounts[symbol.kind.rawValue, default: 0] += 1
            switch confidence {
            case .high: highConfidenceCount += 1
            case .medium: mediumConfidenceCount += 1
            case .low: lowConfidenceCount += 1
            }
        }
        let confidenceBreakdown = DeadCodeResult.AnalysisStatistics.ConfidenceBreakdown(
            high: highConfidenceCount,
            medium: mediumConfidenceCount,
            low: lowConfidenceCount
        )
        let statistics = DeadCodeResult.AnalysisStatistics(
            totalSymbols: allSymbols.count,
            entryPointCount: classification.entryPoints.count,
            liveCount: liveSymbols.count,
            deadCount: deadSymbols.count,
            ignoredCount: classification.ignored.count,
            analysisTimeMs: elapsedMilliseconds,
            byConfidence: confidenceBreakdown,
            byKind: kindCounts
        )
        return DeadCodeResult(
            entryPoints: classification.entryPoints,
            liveSymbols: liveSymbols,
            deadSymbolsWithConfidence: deadSymbols,
            ignoredSymbols: classification.ignored,
            statistics: statistics
        )
    }

    // MARK: - Confidence Calculation

    /// Calculate confidence level for a dead symbol
    private func calculateConfidence(for symbol: Symbol) -> DeadCodeConfidence {
        switch symbol.accessibility {
        case .private, .fileprivate:
            // Private symbols with no references are definitely dead
            return .high
        case .internal, .package:
            // Internal/package symbols might be used via reflection or in tests
            return .medium
        case .public, .open:
            // Public symbols might be used by external consumers not in analyzed scope
            return .low
        }
    }

    // MARK: - Entry Point Detection

    /// Check if a symbol is an entry point
    public func isEntryPoint(_ symbol: Symbol) -> Bool {
        // Check accessibility-based entry points
        if configuration.treatOpenAsEntryPoint && symbol.accessibility == .open {
            return true
        }

        if configuration.treatPublicAsEntryPoint && symbol.accessibility == .public {
            return true
        }

        // Check attribute-based entry points
        for attribute in symbol.attributes {
            if configuration.entryPointAttributes.contains(attribute.name) {
                return true
            }
        }

        // Check file pattern-based entry points
        let filePath = symbol.location.file.path
        for pattern in configuration.entryPointFilePatterns {
            if matchesGlobPattern(filePath, pattern: pattern) {
                return true
            }
        }

        // XCTest classes and test methods are entry points
        if isTestSymbol(symbol) {
            return true
        }

        return false
    }

    /// Check if a symbol should be ignored from dead code analysis
    public func shouldIgnore(_ symbol: Symbol) -> Bool {
        // Check ignored prefixes
        for prefix in configuration.ignoredPrefixes {
            if symbol.name.hasPrefix(prefix) {
                return true
            }
        }

        // Check ignored method names (for framework callbacks like SwiftSyntax visitors)
        // Functions with a parent are methods
        if symbol.kind == .function {
            if configuration.ignoredMethodNames.contains(symbol.name) {
                return true
            }
        }

        // Check ignored patterns
        for pattern in configuration.ignoredPatterns {
            if matchesGlobPattern(symbol.qualifiedName, pattern: pattern) {
                return true
            }
        }

        // Protocol requirements should be ignored - they are implicitly live if the protocol is live
        // and their implementations are tracked separately
        if let parentID = symbol.parentID,
           let parent = graph.symbol(for: parentID),
           parent.kind == .protocol {
            return true
        }

        // Protocol extension default implementations should be ignored
        // They're implicitly live because they provide default behavior for protocol conformers
        if let parentID = symbol.parentID,
           let parent = graph.symbol(for: parentID),
           parent.kind == .extension {
            // Check if the extension is extending a protocol
            // Extension qualifiedName format is "ExtendedTypeName" or "ExtendedTypeName.SubType"
            let extendedTypeName = parent.name
            // Look for a protocol with this name
            if let extendedType = graph.symbols(named: extendedTypeName).first,
               extendedType.kind == SymbolKind.protocol {
                return true
            }
        }

        // Associated types are protocol requirements
        if symbol.kind == .associatedType {
            return true
        }

        // Extensions themselves are not "dead" - their members can be
        if symbol.kind == .extension {
            return true
        }

        // Deinitializers are always called automatically
        if symbol.kind == .deinitializer {
            return true
        }

        return false
    }

    // MARK: - Reachability Helpers

    private func enqueue(
        _ symbolID: SymbolID,
        visited: Set<SymbolID>,
        scheduled: inout Set<SymbolID>,
        queue: inout [SymbolID]
    ) {
        guard !visited.contains(symbolID), scheduled.insert(symbolID).inserted else { return }
        queue.append(symbolID)
    }

    /// Mark children of a symbol as live
    private func markChildrenLive(
        of symbolID: SymbolID,
        visited: Set<SymbolID>,
        scheduled: inout Set<SymbolID>,
        queue: inout [SymbolID]
    ) {
        guard let symbol = graph.symbol(for: symbolID) else { return }

        let children = graph.directChildren(of: symbolID)

        // Check if this type has @main attribute
        let hasMainAttribute = symbol.attributes.contains { $0.name == "main" }

        for child in children {
            if !visited.contains(child.id) {
                // Mark initializers as live if type is live (they're implicitly used)
                if child.kind == .initializer {
                    enqueue(child.id, visited: visited, scheduled: &scheduled, queue: &queue)
                }
                // Deinitializers are always live if the type is live
                if child.kind == .deinitializer {
                    enqueue(child.id, visited: visited, scheduled: &scheduled, queue: &queue)
                }
                // If type has @main, mark static main() function as live
                if hasMainAttribute && child.kind == .function && child.name == "main" {
                    enqueue(child.id, visited: visited, scheduled: &scheduled, queue: &queue)
                }
            }
        }
    }

    /// Mark protocol requirement implementations as live
    private func markProtocolImplementationsLive(
        for symbolID: SymbolID,
        visited: Set<SymbolID>,
        scheduled: inout Set<SymbolID>,
        queue: inout [SymbolID]
    ) {
        guard let symbol = graph.symbol(for: symbolID) else { return }

        // If this is a type, check its protocol conformances
        if isTypeKind(symbol.kind) {
            let conformedProtocols = graph.getConformedProtocols(symbolID)

            for protocolID in conformedProtocols {
                // Get all requirements of this protocol
                let requirements = graph.getProtocolRequirements(protocolID)

                for requirement in requirements {
                    // Find implementations of this requirement in the conforming type
                    let implementations = graph.getImplementingMethods(requirement.id)

                    for implID in implementations {
                        if let impl = graph.symbol(for: implID),
                           impl.parentID == symbolID,
                           !visited.contains(implID) {
                            enqueue(implID, visited: visited, scheduled: &scheduled, queue: &queue)
                        }
                    }
                }
            }
        }

        // If this is a protocol method, mark all implementations
        if symbol.kind == .function || symbol.kind == .variable {
            if let parentID = symbol.parentID,
               let parent = graph.symbol(for: parentID),
               parent.kind == .protocol {
                let implementations = graph.getImplementingMethods(symbolID)
                for implID in implementations where !visited.contains(implID) {
                    enqueue(implID, visited: visited, scheduled: &scheduled, queue: &queue)
                }
            }
        }
    }

    /// Mark synthesized members as live for special protocols (Codable, Equatable, etc.)
    private func markSynthesizedMembersLive(
        for symbolID: SymbolID,
        visited: Set<SymbolID>,
        scheduled: inout Set<SymbolID>,
        queue: inout [SymbolID]
    ) {
        guard let symbol = graph.symbol(for: symbolID), isTypeKind(symbol.kind) else { return }
        let policies: [SynthesizedMemberPolicy] = synthesizedProtocolNames(for: symbolID).compactMap {
            protocolName -> SynthesizedMemberPolicy? in
            guard configuration.synthesizedMemberProtocols.contains(protocolName) else {
                return nil
            }
            return Self.synthesizedMemberPolicies[protocolName]
        }
        guard !policies.isEmpty else { return }

        for child in graph.directChildren(of: symbolID) {
            if policies.contains(where: { $0.includes(child) }) {
                enqueue(child.id, visited: visited, scheduled: &scheduled, queue: &queue)
            }
            if child.kind == .enum,
               child.name == "CodingKeys",
               policies.contains(where: { $0.includesCodingKeyCases }) {
                for codingKey in graph.directChildren(of: child.id) where codingKey.kind == .case {
                    enqueue(codingKey.id, visited: visited, scheduled: &scheduled, queue: &queue)
                }
            }
        }
    }

    private func synthesizedProtocolNames(for symbolID: SymbolID) -> Set<String> {
        var names = graph.getConformedProtocolNames(symbolID)
        for protocolID in graph.getConformedProtocols(symbolID) {
            if let protocolSymbol = graph.symbol(for: protocolID) {
                names.insert(protocolSymbol.name)
            }
        }
        return names
    }

    // MARK: - Utility Methods

    /// Check if a symbol kind represents a type
    private func isTypeKind(_ kind: SymbolKind) -> Bool {
        switch kind {
        case .class, .struct, .enum, .actor:
            return true
        default:
            return false
        }
    }

    /// Check if a symbol is a test (XCTest class or test method)
    private func isTestSymbol(_ symbol: Symbol) -> Bool {
        guard testSourcePaths.contains(symbol.location.file.standardizedFileURL.path) else {
            return false
        }

        // Check if it's a test class (ends with Tests or Test)
        if symbol.kind == .class {
            if symbol.name.hasSuffix("Tests") || symbol.name.hasSuffix("Test") {
                return true
            }
        }

        // Check if it's a test method (starts with test)
        if symbol.kind == .function && symbol.name.hasPrefix("test") {
            return true
        }

        return false
    }

    /// Simple glob pattern matching
    private func matchesGlobPattern(_ string: String, pattern: String) -> Bool {
        // Convert glob to regex
        var regex = "^"
        for char in pattern {
            switch char {
            case "*":
                regex += ".*"
            case "?":
                regex += "."
            case ".":
                regex += "\\."
            case "/":
                regex += "/"
            default:
                regex += String(char)
            }
        }
        regex += "$"

        // Handle ** for recursive directory matching
        regex = regex.replacingOccurrences(of: ".*.*", with: ".*")

        guard let re = try? NSRegularExpression(pattern: regex, options: []) else {
            return false
        }

        let range = NSRange(string.startIndex..., in: string)
        return re.firstMatch(in: string, options: [], range: range) != nil
    }
}
