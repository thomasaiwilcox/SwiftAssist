import Foundation

// strictswift:ignore-file circular-dependency -- SourceKitClient↔CursorInfo is intentional result type pattern

// MARK: - SourceKit Client

/// A client for querying SourceKit for type information
///
/// This client uses the SourceKit C API (via dlopen) and provides methods for:
/// - Cursor info queries (get type of expression at location)
/// - Document structure queries (get symbol tree)
/// - Code completion (for checking available members)
///
/// The client uses caching to avoid redundant queries for the same location.
public actor SourceKitClient {
    private static let defaultRequestTimeout: TimeInterval = 5.0

    typealias QueryExecutor = @Sendable (
        _ offset: Int64,
        _ file: String,
        _ sourceText: String,
        _ compilerArguments: [String],
        _ timeout: TimeInterval
    ) async throws -> CursorInfoResult

    // MARK: - Types

    /// Result of a cursor info query
    public struct CursorInfo: Sendable {
        /// SourceKit's resolved declaration name.
        public let name: String?

        /// The fully qualified type name (e.g., "Swift.String", "MyModule.MyClass")
        public let typeName: String?

        /// The USR (Unified Symbol Resolution) identifier
        public let usr: String?

        /// The kind of symbol (function, property, class, etc.)
        public let kind: SymbolKind?

        /// Whether the symbol is defined in the project or external
        public let isInternal: Bool

        /// The module where the symbol is defined
        public let moduleName: String?

        /// Declaration text (for functions, includes signature)
        public let declaration: String?

        /// Documentation comment if available
        public let documentation: String?

        public init(
            name: String?,
            typeName: String? = nil,
            usr: String?,
            kind: SymbolKind? = nil,
            isInternal: Bool,
            moduleName: String?,
            declaration: String?,
            documentation: String? = nil
        ) {
            self.name = name
            self.typeName = typeName
            self.usr = usr
            self.kind = kind
            self.isInternal = isInternal
            self.moduleName = moduleName
            self.declaration = declaration
            self.documentation = documentation
        }

        public enum SymbolKind: String, Sendable {
            case `class` = "source.lang.swift.decl.class"
            case `struct` = "source.lang.swift.decl.struct"
            case `enum` = "source.lang.swift.decl.enum"
            case `protocol` = "source.lang.swift.decl.protocol"
            case actor = "source.lang.swift.decl.actor"
            case function = "source.lang.swift.decl.function.free"
            case method = "source.lang.swift.decl.function.method.instance"
            case staticMethod = "source.lang.swift.decl.function.method.static"
            case classMethod = "source.lang.swift.decl.function.method.class"
            case property = "source.lang.swift.decl.var.instance"
            case staticProperty = "source.lang.swift.decl.var.static"
            case classProperty = "source.lang.swift.decl.var.class"
            case globalVariable = "source.lang.swift.decl.var.global"
            case localVariable = "source.lang.swift.decl.var.local"
            case parameter = "source.lang.swift.decl.var.parameter"
            case `typealias` = "source.lang.swift.decl.typealias"
            case associatedType = "source.lang.swift.decl.associatedtype"
            case genericTypeParam = "source.lang.swift.decl.generic_type_param"
            case `extension` = "source.lang.swift.decl.extension"
            case enumCase = "source.lang.swift.decl.enumelement"
            case initializer = "source.lang.swift.decl.function.constructor"
            case `deinit` = "source.lang.swift.decl.function.destructor"
            case `subscript` = "source.lang.swift.decl.function.subscript"
            case accessor = "source.lang.swift.decl.function.accessor.getter"
            case unknown

            private static let knownKinds: [String: Self] = [
                Self.class.rawValue: .class,
                Self.struct.rawValue: .struct,
                Self.enum.rawValue: .enum,
                Self.protocol.rawValue: .protocol,
                Self.actor.rawValue: .actor,
                Self.function.rawValue: .function,
                Self.method.rawValue: .method,
                Self.staticMethod.rawValue: .staticMethod,
                Self.classMethod.rawValue: .classMethod,
                Self.property.rawValue: .property,
                Self.staticProperty.rawValue: .staticProperty,
                Self.classProperty.rawValue: .classProperty,
                Self.globalVariable.rawValue: .globalVariable,
                Self.localVariable.rawValue: .localVariable,
                Self.parameter.rawValue: .parameter,
                Self.typealias.rawValue: .typealias,
                Self.associatedType.rawValue: .associatedType,
                Self.genericTypeParam.rawValue: .genericTypeParam,
                Self.extension.rawValue: .extension,
                Self.enumCase.rawValue: .enumCase,
                Self.initializer.rawValue: .initializer,
                Self.deinit.rawValue: .deinit,
                Self.subscript.rawValue: .subscript
            ]

            public init(rawValue: String) {
                let declarationKind = rawValue.replacingOccurrences(
                    of: ".ref.",
                    with: ".decl."
                )
                if let knownKind = Self.knownKinds[declarationKind] {
                    self = knownKind
                } else {
                    self = rawValue.contains("accessor") ? .accessor : .unknown
                }
            }
        }
    }

    /// Query location
    public struct Location: Hashable, Sendable {
        public let file: String
        public let line: Int
        public let column: Int

        public init(file: String, line: Int, column: Int) {
            self.file = file
            self.line = line
            self.column = column
        }
    }

    /// Error types for SourceKit operations
    public enum SourceKitError: Error, Sendable {
        case notAvailable(String)
        case loadFailed(String)
        case queryFailed(String)
        case parseError(String)
        case timeout
    }

    public struct RuntimeHealth: Sendable, Equatable {
        public let consecutiveFailures: Int
        public let degradationReason: String?

        public init(consecutiveFailures: Int, degradationReason: String?) {
            self.consecutiveFailures = consecutiveFailures
            self.degradationReason = degradationReason
        }
    }

    // MARK: - State

    private let projectRoot: URL
    private let compilerArguments: [String]
    private let buildContext: SwiftPMBuildContext
    private let sourceFilesByPath: [String: SourceFile]
    private let queryContextsByPath: [String: QueryFileContext]
    private let projectModuleNames: Set<String>
    private let packageManifestText: String?
    private let totalBudget: TimeInterval?
    private let queryExecutor: QueryExecutor?
    private var semanticDeadline: Date?

    /// The underlying SourceKit service (uses C API)
    private var service: SourceKitDService?

    /// Cache of cursor info queries
    private enum CursorCacheEntry: Sendable {
        case hit(CursorInfo)
        case miss
    }
    private var cursorCache: [Location: CursorCacheEntry] = [:]
    private var indexCache: [String: [SourceKitIndexReference]] = [:]
    private var fallbackSourceCache: [String: (text: String, lineStarts: [Int])] = [:]

    /// Cache hit/miss statistics
    private var cacheHits: Int = 0
    private var cacheMisses: Int = 0
    private var consecutiveFailures: Int = 0
    private var disabledReason: String?

    /// Whether SourceKit has been initialized
    private var isInitialized: Bool = false

    // MARK: - Initialization

    /// Initialize the SourceKit client
    /// - Parameters:
    ///   - projectRoot: Root of the Swift project
    ///   - compilerArguments: Additional compiler arguments (e.g., from Package.swift)
    public init(
        projectRoot: URL,
        compilerArguments: [String] = []
    ) {
        // strictswift:ignore code-duplication -- deprecated compatibility initializer intentionally mirrors this designated initializer
        let buildContext = SwiftPMBuildContext.load(projectRoot: projectRoot)
        self.projectRoot = projectRoot.standardizedFileURL
        self.compilerArguments = compilerArguments
        self.buildContext = buildContext
        self.sourceFilesByPath = [:]
        self.queryContextsByPath = [:]
        self.projectModuleNames = buildContext.moduleNames
        self.packageManifestText = Self.loadPackageManifest(projectRoot: projectRoot)
        self.totalBudget = nil
        self.semanticDeadline = nil
        self.queryExecutor = nil
    }

    /// Legacy initializer for compatibility
    /// - Parameters:
    ///   - sourceKitPath: Path to sourcekit (ignored, uses C API now)
    ///   - projectRoot: Root of the Swift project
    ///   - compilerArguments: Additional compiler arguments
    @available(*, deprecated, message: "sourceKitPath is no longer used; use init(projectRoot:compilerArguments:)")
    public init(
        sourceKitPath: String,
        projectRoot: URL,
        compilerArguments: [String] = []
    ) {
        let buildContext = SwiftPMBuildContext.load(projectRoot: projectRoot)
        self.projectRoot = projectRoot.standardizedFileURL
        self.compilerArguments = compilerArguments
        self.buildContext = buildContext
        self.sourceFilesByPath = [:]
        self.queryContextsByPath = [:]
        self.projectModuleNames = buildContext.moduleNames
        self.packageManifestText = Self.loadPackageManifest(projectRoot: projectRoot)
        self.totalBudget = nil
        self.semanticDeadline = nil
        self.queryExecutor = nil
    }

    init(
        projectRoot: URL,
        sourceFiles: [SourceFile],
        buildContext: SwiftPMBuildContext,
        totalBudget: TimeInterval?,
        queryExecutor: QueryExecutor? = nil
    ) {
        let sourceFilesByPath = Dictionary(
            uniqueKeysWithValues: sourceFiles.map {
                ($0.url.standardizedFileURL.path, $0)
            }
        )
        self.projectRoot = projectRoot.standardizedFileURL
        self.compilerArguments = []
        self.buildContext = buildContext
        self.sourceFilesByPath = sourceFilesByPath
        self.queryContextsByPath = Self.makeQueryContexts(
            sourceFilesByPath: sourceFilesByPath,
            buildContext: buildContext
        )
        self.projectModuleNames = buildContext.moduleNames
        self.packageManifestText = Self.loadPackageManifest(projectRoot: projectRoot)
        self.totalBudget = totalBudget
        self.queryExecutor = queryExecutor
        self.semanticDeadline = nil
    }

    /// Create a SourceKitClient using auto-detected configuration
    public static func create(
        for projectRoot: URL,
        capabilities: SemanticCapabilities,
        buildPath: URL? = nil,
        sourceFiles: [SourceFile] = [],
        totalBudget: TimeInterval? = nil
    ) throws -> SourceKitClient? {
        // Check if SourceKit is available via C API
        guard capabilities.sourceKitAvailable else {
            return nil
        }

        let buildContext = SwiftPMBuildContext.load(
            projectRoot: projectRoot,
            buildPath: buildPath
        )
        return SourceKitClient(
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            buildContext: buildContext,
            totalBudget: totalBudget
        )
    }

    /// Whether an existing SwiftPM build description covers at least one
    /// admitted source. SourceKit availability alone is not sufficient.
    public var hasUsableBuildContext: Bool {
        sourceFilesByPath.keys.contains {
            buildContext.arguments(for: URL(fileURLWithPath: $0)) != nil
        }
    }

    /// Whether every admitted source is covered by the exact SwiftPM build
    /// metadata used for SourceKit queries.
    public var hasCompleteBuildContext: Bool {
        !sourceFilesByPath.isEmpty && sourceFilesByPath.keys.allSatisfy {
            buildContext.arguments(for: URL(fileURLWithPath: $0)) != nil
        }
    }

    /// Admitted sources for which the selected build metadata has no compiler
    /// invocation. A complete semantic export must reject this condition.
    public var sourcePathsWithoutBuildContext: [String] {
        sourceFilesByPath.keys.filter {
            buildContext.arguments(for: URL(fileURLWithPath: $0)) == nil
        }.sorted()
    }

    /// Executes one real declaration query before semantic capabilities are
    /// exposed to rules.
    public func preflight() async throws {
        guard disabledReason == nil else {
            throw SourceKitError.notAvailable(disabledReason ?? "Semantic analysis disabled")
        }
        let candidates = sourceFilesByPath.values.sorted { $0.url.path < $1.url.path }
        guard let candidate = candidates.first(where: {
            buildContext.arguments(for: $0.url) != nil &&
                $0.semanticPreflightLocation() != nil
        }), let location = candidate.semanticPreflightLocation() else {
            throw SourceKitError.notAvailable(
                "No existing SwiftPM build context covers an analyzable declaration"
            )
        }
        let info = try await cursorInfo(
            file: candidate.url.path,
            line: location.line,
            column: location.column
        )
        guard info != nil else {
            throw SourceKitError.queryFailed(
                "SourceKit preflight returned no declaration information"
            )
        }
        if semanticDeadline == nil, let totalBudget {
            semanticDeadline = Date().addingTimeInterval(totalBudget)
        }
    }

    public var runtimeHealth: RuntimeHealth {
        RuntimeHealth(
            consecutiveFailures: consecutiveFailures,
            degradationReason: disabledReason
        )
    }

    /// Initialize the SourceKit service (lazy initialization)
    private func ensureInitialized() async throws {
        guard !isInitialized else { return }
        if queryExecutor != nil {
            isInitialized = true
            return
        }

        let svc = SourceKitDService()
        try await svc.initialize()
        self.service = svc
        self.isInitialized = true
    }

    // MARK: - Queries

    /// Get type information for a location in a source file
    /// - Parameters:
    ///   - file: Path to the source file
    ///   - line: 1-indexed line number
    ///   - column: 1-indexed column number
    /// - Returns: CursorInfo if available
    public func cursorInfo(
        file: String,
        line: Int,
        column: Int
    ) async throws -> CursorInfo? {
        let location = Location(file: file, line: line, column: column)

        // Check cache first
        if let cached = cursorCache[location] {
            cacheHits += 1
            switch cached {
            case .hit(let info): return info
            case .miss: return nil
            }
        }

        cacheMisses += 1
        try checkRuntimeAvailability()

        // Ensure SourceKit is initialized
        try await ensureInitialized()

        do {
            let result = try await runCursorInfoQuery(location: location)
            try checkRuntimeAvailability()
            cursorCache[location] = result.map(CursorCacheEntry.hit) ?? .miss
            consecutiveFailures = 0
            return result
        } catch {
            registerFailure(error)
            throw error
        }
    }

    /// Batch query for multiple locations (more efficient than individual queries)
    public func batchCursorInfo(
        locations: [Location]
    ) async throws -> [Location: CursorInfo] {
        var results: [Location: CursorInfo] = [:]
        var uncachedLocations: [Location] = []
        for location in locations {
            if let cached = cursorCache[location] {
                cacheHits += 1
                if case .hit(let info) = cached {
                    results[location] = info
                }
            } else {
                uncachedLocations.append(location)
            }
        }

        for location in uncachedLocations.sorted(by: Self.locationOrdering) {
            if let info = try await cursorInfo(
                file: location.file,
                line: location.line,
                column: location.column
            ) {
                results[location] = info
            }
        }

        return results
    }

    /// Resolve all declaration-bound references in one source file with a
    /// single SourceKit compiler request. Graph enrichment uses this bulk path;
    /// cursor info remains authoritative for clients needing declaration text.
    func indexedReferences(in file: String) async throws -> [SourceKitIndexReference] {
        let path = URL(fileURLWithPath: file).standardizedFileURL.path
        if let cached = indexCache[path] {
            cacheHits += 1
            return cached
        }

        cacheMisses += 1
        try checkRuntimeAvailability()
        try await ensureInitialized()
        guard let service else {
            throw SourceKitError.notAvailable("SourceKit service not initialized")
        }

        let sourceText: String
        let resolvedArguments: [String]
        if let context = queryContextsByPath[path] {
            sourceText = context.sourceText
            resolvedArguments = context.compilerArguments
        } else {
            sourceText = try String(contentsOfFile: path, encoding: .utf8)
            resolvedArguments = compilerArguments
        }

        var arguments = [path]
        arguments.append(contentsOf: resolvedArguments)
        do {
            let references = try await service.indexSource(
                in: path,
                sourceText: sourceText,
                compilerArgs: arguments,
                timeout: requestTimeout()
            )
            try checkRuntimeAvailability()
            indexCache[path] = references
            consecutiveFailures = 0
            return references
        } catch {
            registerFailure(error)
            throw error
        }
    }

    /// Returns candidate locations that SourceKit proves share the queried
    /// file-local binding. `nil` means the optimization is unavailable and no
    /// related-identifiers request was made.
    func relatedIdentifierLocations(
        at location: Location,
        identifier: String,
        among candidates: [Location]
    ) async throws -> Set<Location>? {
        guard queryExecutor == nil else { return nil }
        try checkRuntimeAvailability()
        try await ensureInitialized()
        let input = try queryInput(for: location)
        guard let service else {
            throw SourceKitError.notAvailable("SourceKit service not initialized")
        }
        var arguments = [location.file]
        arguments.append(contentsOf: input.compilerArguments)
        let related = try await service.relatedIdentifiers(
            at: Int64(input.offset),
            in: location.file,
            sourceText: input.sourceText,
            compilerArgs: arguments,
            timeout: requestTimeout()
        )
        guard related.name == identifier else { return [] }

        var matches = Set<Location>()
        matches.reserveCapacity(min(candidates.count, related.offsets.count))
        for candidate in candidates where candidate.file == location.file {
            if related.offsets.contains(try queryInput(for: candidate).offset) {
                matches.insert(candidate)
            }
        }
        return matches
    }

    /// Clear the query cache
    public func clearCache() {
        cursorCache.removeAll()
        indexCache.removeAll()
        cacheHits = 0
        cacheMisses = 0
    }

    /// Get cache statistics
    public var cacheStatistics: (hits: Int, misses: Int, hitRate: Double) {
        let total = cacheHits + cacheMisses
        let rate = total > 0 ? Double(cacheHits) / Double(total) : 0.0
        return (cacheHits, cacheMisses, rate)
    }

    // MARK: - Private Query Implementation (C API)

    private func runCursorInfoQuery(location: Location) async throws -> CursorInfo? {
        let input = try queryInput(for: location)
        var arguments = [location.file]
        arguments.append(contentsOf: input.compilerArguments)

        let result: CursorInfoResult
        if let queryExecutor {
            result = try await queryExecutor(
                Int64(input.offset),
                location.file,
                input.sourceText,
                arguments,
                requestTimeout()
            )
        } else {
            guard let service else {
                throw SourceKitError.notAvailable("SourceKit service not initialized")
            }
            result = try await service.cursorInfo(
                at: Int64(input.offset),
                in: location.file,
                sourceText: input.sourceText,
                compilerArgs: arguments,
                timeout: requestTimeout()
            )
        }
        return convertToCursorInfo(result)
    }

    private func convertToCursorInfo(_ result: CursorInfoResult) -> CursorInfo? {
        // Only return if we got meaningful info
        guard result.hasData else { return nil }

        let kind: CursorInfo.SymbolKind? = result.kind.flatMap { CursorInfo.SymbolKind(rawValue: $0) }

        // Determine if internal
        let isInternal: Bool
        if let module = result.moduleName {
            isInternal = isProjectModule(module)
        } else {
            isInternal = !result.isSystem
        }

        return CursorInfo(
            name: result.name,
            typeName: result.typeName,
            usr: result.usr,
            kind: kind,
            isInternal: isInternal,
            moduleName: result.moduleName,
            declaration: result.annotatedDecl,
            documentation: result.docFullAsXML
        )
    }

    private struct QueryFileContext: Sendable {
        let sourceText: String
        let compilerArguments: [String]
    }

    private struct QueryInput: Sendable {
        let sourceText: String
        let offset: Int
        let compilerArguments: [String]
    }

    private func queryInput(for location: Location) throws -> QueryInput {
        let standardizedPath = URL(fileURLWithPath: location.file).standardizedFileURL.path
        if let sourceFile = sourceFilesByPath[standardizedPath] {
            guard let context = queryContextsByPath[standardizedPath] else {
                throw SourceKitError.notAvailable(
                    "No existing SwiftPM build context for '\(standardizedPath)'"
                )
            }
            guard let offset = sourceFile.utf8Offset(
                line: location.line,
                column: location.column
            ) else {
                throw SourceKitError.parseError("Invalid source location \(location)")
            }
            return QueryInput(
                sourceText: context.sourceText,
                offset: offset,
                compilerArguments: context.compilerArguments
            )
        }

        // Compatibility path for direct public clients. The file and line
        // table are still loaded once and reused, but Analyzer never uses this
        // path because it supplies parsed SourceFile values.
        let snapshot: (text: String, lineStarts: [Int])
        if let cached = fallbackSourceCache[standardizedPath] {
            snapshot = cached
        } else {
            let text = try String(contentsOfFile: standardizedPath, encoding: .utf8)
            var starts = [0]
            for (offset, byte) in text.utf8.enumerated() where byte == 0x0A {
                starts.append(offset + 1)
            }
            snapshot = (text, starts)
            fallbackSourceCache[standardizedPath] = snapshot
        }
        guard location.line > 0, location.line <= snapshot.lineStarts.count else {
            throw SourceKitError.parseError("Invalid source location \(location)")
        }
        return QueryInput(
            sourceText: snapshot.text,
            offset: snapshot.lineStarts[location.line - 1] + max(0, location.column - 1),
            compilerArguments: compilerArguments
        )
    }

    private func isProjectModule(_ moduleName: String) -> Bool {
        if projectModuleNames.contains(moduleName) {
            return true
        }
        if packageManifestText?.contains("\"\(moduleName)\"") == true {
            return true
        }

        // Check if there's a source directory with this name
        let sourcesPath = projectRoot.appendingPathComponent("Sources/\(moduleName)")
        if FileManager.default.fileExists(atPath: sourcesPath.path) {
            return true
        }

        return false
    }

    private static func makeQueryContexts(
        sourceFilesByPath: [String: SourceFile],
        buildContext: SwiftPMBuildContext
    ) -> [String: QueryFileContext] {
        var contexts: [String: QueryFileContext] = [:]
        contexts.reserveCapacity(sourceFilesByPath.count)
        for (path, sourceFile) in sourceFilesByPath {
            guard let arguments = buildContext.arguments(for: sourceFile.url) else {
                continue
            }
            contexts[path] = QueryFileContext(
                sourceText: sourceFile.source(),
                compilerArguments: arguments.compilerArguments +
                    arguments.moduleSources.filter { $0 != path }
            )
        }
        return contexts
    }

    private static func loadPackageManifest(projectRoot: URL) -> String? {
        try? String(
            contentsOf: projectRoot.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
    }

    private func checkRuntimeAvailability() throws {
        if let disabledReason {
            throw SourceKitError.notAvailable(disabledReason)
        }
        if let semanticDeadline, Date() >= semanticDeadline {
            let reason = "Total semantic budget exhausted"
            disabledReason = reason
            throw SourceKitError.timeout
        }
    }

    private func requestTimeout() -> TimeInterval {
        guard let semanticDeadline else { return Self.defaultRequestTimeout }
        return max(0.001, min(1.0, semanticDeadline.timeIntervalSinceNow))
    }

    private func registerFailure(_ error: Error) {
        consecutiveFailures += 1
        if semanticDeadline.map({ Date() >= $0 }) == true {
            disabledReason = "Total semantic budget exhausted"
        } else if consecutiveFailures >= 3 {
            disabledReason = "SourceKit disabled after three consecutive request failures: \(error)"
        }
    }

    private static func locationOrdering(_ lhs: Location, _ rhs: Location) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        return lhs.column < rhs.column
    }

}

// MARK: - Convenience Extensions

extension SourceKitClient.CursorInfo {
    /// Whether this is a type declaration (class, struct, enum, protocol)
    public var isTypeDeclaration: Bool {
        switch kind {
        case .class, .struct, .enum, .protocol:
            return true
        default:
            return false
        }
    }

    /// Whether this is a function or method
    public var isCallable: Bool {
        switch kind {
        case .function, .method, .staticMethod, .classMethod, .initializer:
            return true
        default:
            return false
        }
    }

    /// Whether this is a property or variable
    public var isVariable: Bool {
        switch kind {
        case .property, .staticProperty, .classProperty, .globalVariable, .localVariable, .parameter:
            return true
        default:
            return false
        }
    }
}
