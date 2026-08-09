import Foundation

extension GlobalReferenceGraph {
    // MARK: - Reference Resolution

    /// Resolve a reference to potential matching symbols
    /// Returns all candidates that could match (conservative approach for dead code detection)
    public func resolveReference(
        _ ref: SymbolReference,
        fromFile file: SourceFile
    ) -> [SymbolID] {
        lock.lock()
        defer { lock.unlock() }

        // Step 1: Get all symbols with matching name
        guard let nameMatches = symbolsByName[ref.referencedName], !nameMatches.isEmpty else {
            return []
        }

        var candidates = nameMatches

        // Step 2: Filter by kind compatibility
        candidates = candidates.filter { id in
            guard let symbol = symbolsByID[id] else { return false }
            return isKindCompatible(referenceKind: ref.kind, symbolKind: symbol.kind)
        }

        if candidates.isEmpty {
            return []
        }

        // Step 3: If inferredBaseType is available, prioritize type matches
        if let baseType = ref.inferredBaseType {
            let typeMatches = candidates.filter { id in
                guard let symbol = symbolsByID[id] else { return false }
                // Check if symbol is a member of the base type
                // Handle both "Type.member" and "Module.Type.member" patterns
                let qualifiedName = symbol.qualifiedName

                // Direct match: "BaseType.member"
                if qualifiedName.hasPrefix(baseType + ".") {
                    return true
                }

                // Module-qualified match: "*.BaseType.member"
                // Check if qualified name contains ".BaseType." anywhere
                if qualifiedName.contains("." + baseType + ".") {
                    return true
                }

                // Also check if the parent's name matches the base type
                if let parentID = symbol.parentID,
                   let parent = symbolsByID[parentID],
                   parent.name == baseType {
                    return true
                }

                return false
            }
            if !typeMatches.isEmpty {
                return typeMatches
            }
        }

        // Step 4: Use scope context for same-scope prioritization
        if !ref.scopeContext.isEmpty {
            let scopeMatches = candidates.filter { id in
                guard let symbol = symbolsByID[id] else { return false }
                // Check if symbol is in the same scope or a parent scope
                return isScopeCompatible(referenceScope: ref.scopeContext, symbolQualifiedName: symbol.qualifiedName)
            }
            if !scopeMatches.isEmpty {
                return scopeMatches
            }
        }

        // Step 5: Use imports to filter external module candidates
        let moduleMatches = filterByImports(candidates, fileImports: file.imports)
        if !moduleMatches.isEmpty {
            return moduleMatches
        }

        // Step 6: Return all remaining candidates (conservative approach)
        return candidates
    }

    /// Check if a reference kind is compatible with a symbol kind
    private func isKindCompatible(referenceKind: ReferenceKind, symbolKind: SymbolKind) -> Bool {
        switch referenceKind {
        case .functionCall:
            return symbolKind == .function || symbolKind == .initializer
        case .initializer:
            return symbolKind == .class || symbolKind == .struct ||
                   symbolKind == .enum || symbolKind == .actor
        case .propertyAccess:
            return symbolKind == .variable || symbolKind == .case
        case .typeReference, .inheritance, .conformance, .extensionTarget, .genericArgument:
            return symbolKind == .class || symbolKind == .struct ||
                   symbolKind == .enum || symbolKind == .protocol ||
                   symbolKind == .actor || symbolKind == .typeAlias
        case .enumCase:
            return symbolKind == .case
        case .identifier:
            // Could be anything - function, variable, type
            return true
        }
    }

    /// Check if symbol's scope is compatible with reference scope
    private func isScopeCompatible(referenceScope: String, symbolQualifiedName: String) -> Bool {
        // A top-level declaration is visible from every lexical scope.
        guard let separator = symbolQualifiedName.lastIndex(of: ".") else {
            return true
        }

        // An unqualified reference can resolve to a declaration in the same
        // lexical scope or any containing scope. The former implementation
        // started its prefix loop at the empty string, so every candidate
        // matched while repeatedly splitting/joining Unicode strings.
        let declarationScope = symbolQualifiedName[..<separator]
        guard !declarationScope.isEmpty else { return true }
        let scopePrefix = String(declarationScope)
        return referenceScope == scopePrefix ||
            referenceScope.hasPrefix(scopePrefix + ".")
    }

    /// Filter candidates by module imports
    private func filterByImports(_ candidates: [SymbolID], fileImports: [Import]) -> [SymbolID] {
        let importedModules = Set(fileImports.map { $0.moduleName })

        return candidates.filter { id in
            // Include if symbol's module is imported or is the same module
            importedModules.contains(id.moduleName) || id.moduleName == "Unknown"
        }
    }

    // MARK: - Graph Construction

    /// Build the reference graph from a collection of source files
    public func build(from files: [SourceFile]) {
        clear()

        lock.lock()
        for file in files {
            sourceFilesByURL[file.url] = file
        }
        let uniqueFiles = sourceFilesByURL.values.sorted { $0.url.path < $1.url.path }
        lock.unlock()

        // Pass 1: Register all symbols
        for file in uniqueFiles {
            for symbol in file.symbols {
                registerSymbol(symbol)
            }
        }

        rebuildDerivedState(from: uniqueFiles)
    }

    /// Recompute every relationship whose truth can change when declarations
    /// change, while retaining the symbol indexes and any explicitly registered
    /// symbols that are not owned by parsed source files.
    private func rebuildDerivedState(from files: [SourceFile]) {
        lock.lock()
        references.removeAll()
        referencedBy.removeAll()
        uniquelyResolvedReferences.removeAll()
        uniquelyResolvedReferencedBy.removeAll()
        couplingReferences.removeAll()
        couplingReferencedBy.removeAll()
        referencesByFile.removeAll()
        staticallyReferencedSymbols.removeAll()
        protocolImplementations.removeAll()
        implementsProtocol.removeAll()
        conformsToProtocolName.removeAll()
        associatedTypeBindings.removeAll()
        conditionalConformances.removeAll()
        sendableConformanceCache.removeAll()
        _unresolvedReferences.removeAll()
        lock.unlock()

        let orderedFiles = files.sorted { $0.url.path < $1.url.path }

        // Collect syntax references once. Protocol conformance discovery and
        // edge resolution consume the same data; walking every large syntax
        // tree twice materially slows project-graph advisory rules.
        var collectedReferences: [URL: [SymbolReference]] = [:]
        collectedReferences.reserveCapacity(orderedFiles.count)
        for file in orderedFiles {
            let collector = ReferenceCollector(
                fileURL: file.url,
                tree: file.tree,
                moduleName: file.moduleName,
                converter: file.cachedLocationConverter
            )
            collector.walk(file.tree)
            collectedReferences[file.url] = collector.references
        }

        // Pass 2: Build protocol conformance mappings
        buildProtocolConformances(from: orderedFiles, referencesByFile: collectedReferences)

        // Pass 3: Build associated type bindings
        buildAssociatedTypeBindings(from: orderedFiles)

        // Pass 4: Build conditional conformance mappings
        buildConditionalConformances(from: orderedFiles)

        // Pass 5: Collect references and resolve edges
        for file in orderedFiles {
            collectAndResolveReferences(
                from: file,
                references: collectedReferences[file.url] ?? []
            )
        }
    }

    /// Build protocol conformance mappings from conformance references
    private func buildProtocolConformances(
        from files: [SourceFile],
        referencesByFile: [URL: [SymbolReference]]
    ) {
        lock.lock()
        defer { lock.unlock() }

        for file in files {
            for ref in referencesByFile[file.url] ?? [] where ref.kind == .conformance {
                // Find the conforming type (scope context)
                let conformingTypes = symbolsByQualifiedName[ref.scopeContext] ??
                                     symbolsByName[ref.scopeContext.split(separator: ".").last.map(String.init) ?? ref.scopeContext] ?? []

                // Find the protocol
                let protocols = symbolsByName[ref.referencedName]?.filter { id in
                    symbolsByID[id]?.kind == .protocol
                } ?? []

                // Create conformance relationships
                for typeID in conformingTypes {
                    // Always store the protocol name for stdlib/external protocol support
                    conformsToProtocolName[typeID, default: []].insert(ref.referencedName)

                    for protocolID in protocols {
                        implementsProtocol[typeID, default: []].insert(protocolID)

                        // Link protocol requirements to implementing methods
                        let requirements = (childrenByParent[protocolID] ?? []).compactMap { symbolsByID[$0] }
                        for requirement in requirements {
                            // Find matching method in conforming type
                            let implementingMethods = (childrenByParent[typeID] ?? [])
                                .compactMap { symbolsByID[$0] }
                                .filter { $0.name == requirement.name }
                            for impl in implementingMethods {
                                protocolImplementations[requirement.id, default: []].insert(impl.id)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Build associated type bindings from typealias declarations
    private func buildAssociatedTypeBindings(from files: [SourceFile]) {
        lock.lock()
        defer { lock.unlock() }

        for file in files {
            for symbol in file.symbols where symbol.kind == .typeAlias {
                // Check if this typealias is inside a type that conforms to a protocol
                guard let parentID = symbol.parentID,
                      let conformedProtocols = implementsProtocol[parentID] else {
                    continue
                }

                // Check if any conformed protocol has an associated type with this name
                for protocolID in conformedProtocols {
                    let protocolRequirements = (childrenByParent[protocolID] ?? [])
                        .compactMap { symbolsByID[$0] }
                        .filter { $0.kind == .associatedType }

                    for req in protocolRequirements where req.name == symbol.name {
                        // This typealias binds the associated type
                        // Note: We'd need to parse the typealias's underlying type
                        // For now, we record the typealias itself as the binding
                        associatedTypeBindings[parentID, default: [:]][symbol.name] = symbol.id
                    }
                }
            }
        }
    }

    /// Build conditional conformance mappings from extension where clauses
    private func buildConditionalConformances(from files: [SourceFile]) {
        var parsedConformances: [ParsedConditionalConformance] = []
        for file in files {
            let collector = ConditionalConformanceCollector(sourceFile: file)
            collector.walk(file.tree)
            parsedConformances.append(contentsOf: collector.conformances)
        }

        lock.lock()
        defer { lock.unlock() }

        for parsed in parsedConformances {
            let qualifiedMatches = symbolsByQualifiedName[parsed.extendedTypeName] ?? []
            let simpleMatches = symbolsByName[parsed.simpleExtendedTypeName] ?? []
            let nominalMatches = (qualifiedMatches.isEmpty ? simpleMatches : qualifiedMatches)
                .filter { identifier in
                    guard let symbol = symbolsByID[identifier] else { return false }
                    return [.actor, .class, .enum, .struct].contains(symbol.kind)
                }
            let sameModuleMatches = nominalMatches.filter {
                $0.moduleName == parsed.moduleName
            }
            let resolvedMatches = sameModuleMatches.isEmpty ? nominalMatches : sameModuleMatches

            // A syntax-only graph must not attach conformance facts to every same-named type.
            guard resolvedMatches.count == 1, let typeID = resolvedMatches.first else { continue }
            conditionalConformances[typeID, default: []].append(
                ConditionalConformance(
                    conformingTypeID: typeID,
                    protocolName: parsed.protocolName,
                    requirements: parsed.requirements,
                    location: parsed.location
                )
            )
        }
    }

    /// Collect references from a file and resolve them to edges
    private func collectAndResolveReferences(
        from file: SourceFile,
        references precollectedReferences: [SymbolReference]? = nil
    ) {
        let references: [SymbolReference]
        if let precollectedReferences {
            references = precollectedReferences
        } else {
            let collector = ReferenceCollector(
                fileURL: file.url,
                tree: file.tree,
                moduleName: file.moduleName,
                converter: file.cachedLocationConverter
            )
            collector.walk(file.tree)
            references = collector.references
        }

        lock.lock()
        // Store references for incremental updates
        referencesByFile[file.url] = references
        lock.unlock()

        var resolvedTargets = Set<SymbolID>()

        // Find the scope context symbol for each reference
        for ref in references {
            let resolved = resolveReference(ref, fromFile: file)

            if resolved.isEmpty {
                lock.lock()
                _unresolvedReferences.append(ref)
                lock.unlock()
            } else {
                resolvedTargets.formUnion(resolved)

                // Find the source symbol (the one containing this reference)
                let sourceSymbols = findContainingSymbol(for: ref, in: file)

                let isUniquelyResolved = sourceSymbols.count == 1 && resolved.count == 1
                if !sourceSymbols.isEmpty {
                    lock.lock()
                    for sourceID in sourceSymbols {
                        for targetID in resolved {
                            recordEdgeLocked(
                                from: sourceID,
                                to: targetID,
                                isUniquelyResolved: isUniquelyResolved,
                                isCouplingEvidence: isCouplingEvidence(
                                    for: ref,
                                    targetID: targetID
                                )
                            )
                        }
                    }
                    lock.unlock()
                }
            }
        }

        lock.lock()
        staticallyReferencedSymbols.formUnion(resolvedTargets)
        lock.unlock()
    }

    /// Whether a syntax-derived edge is stable enough for architecture metrics.
    /// Called with the graph lock held.
    private func isCouplingEvidence(
        for reference: SymbolReference,
        targetID: SymbolID
    ) -> Bool {
        switch reference.kind {
        case .typeReference, .inheritance, .conformance, .extensionTarget,
             .initializer, .genericArgument:
            return true
        case .identifier:
            return false
        case .functionCall, .propertyAccess, .enumCase:
            guard let target = symbolsByID[targetID] else { return false }
            guard let parentID = target.parentID else {
                return reference.kind == .functionCall
            }
            guard let baseType = reference.inferredBaseType else { return false }

            var ownerID: SymbolID? = parentID
            while let candidateID = ownerID,
                  let candidate = symbolsByID[candidateID] {
                if candidate.name == baseType
                    || candidate.qualifiedName == baseType
                    || candidate.qualifiedName.hasSuffix(".\(baseType)") {
                    return true
                }
                ownerID = candidate.parentID
            }
            return false
        }
    }

    /// Find the symbol that contains a reference (based on scope context)
    private func findContainingSymbol(for ref: SymbolReference, in file: SourceFile) -> [SymbolID] {
        lock.lock()
        defer { lock.unlock() }

        if ref.scopeContext.isEmpty {
            // Top-level reference - might be in a top-level function or global
            return []
        }

        // Find symbols matching the scope context
        return symbolsByQualifiedName[ref.scopeContext] ?? []
    }

    // MARK: - Incremental Updates

    /// Add a file to the graph (incremental update)
    public func addFile(_ file: SourceFile) {
        // Treat direct additions as upserts. Without this boundary, repeated
        // watcher events duplicate index entries and retain stale conformance state.
        removeFileState(file.url)

        lock.lock()
        sourceFilesByURL[file.url] = file
        let files = Array(sourceFilesByURL.values)
        lock.unlock()

        // Register symbols
        for symbol in file.symbols {
            registerSymbol(symbol)
        }

        rebuildDerivedState(from: files)
    }

    /// Remove a file from the graph (incremental update)
    private func removeFileState(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }

        // A file can contribute unresolved references even when it declares no
        // symbols, so cleanup must not return early for an empty symbol index.
        let symbolIDs = symbolsByFile[url] ?? []

        // Remove symbols from all indexes
        for symbolID in symbolIDs {
            removeSymbolFromIndexesLocked(symbolID)
            removeSymbolFromRelationshipsLocked(symbolID)
        }

        removeSymbolsFromRelationshipValuesLocked(symbolIDs)

        // Conformance results are cheap to recompute and can depend transitively
        // on any removed protocol, superclass, or updated declaration.
        sendableConformanceCache.removeAll()

        // Remove file tracking
        symbolsByFile.removeValue(forKey: url)
        referencesByFile.removeValue(forKey: url)

        // Remove unresolved references from this file
        _unresolvedReferences.removeAll { $0.location.file == url }
    }

    /// Remove one symbol from declaration indexes while the graph lock is held.
    func removeSymbolFromIndexesLocked(
        _ symbolID: SymbolID,
        preservingChildren: Bool = false
    ) {
        guard let symbol = symbolsByID.removeValue(forKey: symbolID) else { return }

        if let parentID = symbol.parentID {
            childrenByParent[parentID]?.remove(symbolID)
            if childrenByParent[parentID]?.isEmpty == true {
                childrenByParent.removeValue(forKey: parentID)
            }
        }
        if !preservingChildren {
            childrenByParent.removeValue(forKey: symbolID)
        }

        symbolsByFile[symbol.location.file]?.remove(symbolID)
        if symbolsByFile[symbol.location.file]?.isEmpty == true {
            symbolsByFile.removeValue(forKey: symbol.location.file)
        }

        symbolsByName[symbol.name]?.removeAll { $0 == symbolID }
        if symbolsByName[symbol.name]?.isEmpty == true {
            symbolsByName.removeValue(forKey: symbol.name)
        }

        symbolsByQualifiedName[symbol.qualifiedName]?.removeAll { $0 == symbolID }
        if symbolsByQualifiedName[symbol.qualifiedName]?.isEmpty == true {
            symbolsByQualifiedName.removeValue(forKey: symbol.qualifiedName)
        }
    }

    /// Remove one symbol from relationship keys and adjacency values while locked.
    private func removeSymbolFromRelationshipsLocked(_ symbolID: SymbolID) {
        Self.remove(symbolID, from: &references)
        Self.remove(symbolID, from: &referencedBy)
        Self.remove(symbolID, from: &uniquelyResolvedReferences)
        Self.remove(symbolID, from: &uniquelyResolvedReferencedBy)
        Self.remove(symbolID, from: &couplingReferences)
        Self.remove(symbolID, from: &couplingReferencedBy)

        implementsProtocol.removeValue(forKey: symbolID)
        conformsToProtocolName.removeValue(forKey: symbolID)
        protocolImplementations.removeValue(forKey: symbolID)
        associatedTypeBindings.removeValue(forKey: symbolID)
        conditionalConformances.removeValue(forKey: symbolID)
    }

    private static func remove(
        _ symbolID: SymbolID,
        from adjacency: inout [SymbolID: Set<SymbolID>]
    ) {
        adjacency.removeValue(forKey: symbolID)
        for ownerID in Array(adjacency.keys) {
            adjacency[ownerID]?.remove(symbolID)
        }
    }

    /// Remove relationship values that point at declarations removed with a file.
    private func removeSymbolsFromRelationshipValuesLocked(_ symbolIDs: Set<SymbolID>) {
        for ownerID in Array(implementsProtocol.keys) {
            implementsProtocol[ownerID]?.subtract(symbolIDs)
        }
        for requirementID in Array(protocolImplementations.keys) {
            protocolImplementations[requirementID]?.subtract(symbolIDs)
        }
        for ownerID in Array(associatedTypeBindings.keys) {
            associatedTypeBindings[ownerID] = associatedTypeBindings[ownerID]?.filter {
                !symbolIDs.contains($0.value)
            }
        }
    }

    public func removeFile(_ url: URL) {
        removeFileState(url)

        lock.lock()
        sourceFilesByURL.removeValue(forKey: url)
        let files = Array(sourceFilesByURL.values)
        lock.unlock()

        rebuildDerivedState(from: files)
    }

    /// Update a file in the graph (atomic remove + add)
    public func updateFile(_ file: SourceFile) {
        addFile(file)
    }

    /// Clear the entire graph
    public func clear() {
        lock.lock()
        defer { lock.unlock() }

        symbolsByID.removeAll()
        symbolsByName.removeAll()
        symbolsByQualifiedName.removeAll()
        symbolsByFile.removeAll()
        sourceFilesByURL.removeAll()
        childrenByParent.removeAll()
        references.removeAll()
        referencedBy.removeAll()
        uniquelyResolvedReferences.removeAll()
        uniquelyResolvedReferencedBy.removeAll()
        couplingReferences.removeAll()
        couplingReferencedBy.removeAll()
        referencesByFile.removeAll()
        staticallyReferencedSymbols.removeAll()
        protocolImplementations.removeAll()
        implementsProtocol.removeAll()
        conformsToProtocolName.removeAll()
        associatedTypeBindings.removeAll()
        conditionalConformances.removeAll()
        sendableConformanceCache.removeAll()
        _unresolvedReferences.removeAll()
    }

}
