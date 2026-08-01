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
            
            public init(rawValue: String) {
                switch rawValue {
                case "source.lang.swift.decl.class": self = .class
                case "source.lang.swift.decl.struct": self = .struct
                case "source.lang.swift.decl.enum": self = .enum
                case "source.lang.swift.decl.protocol": self = .protocol
                case "source.lang.swift.decl.actor": self = .actor
                case "source.lang.swift.decl.function.free": self = .function
                case "source.lang.swift.decl.function.method.instance": self = .method
                case "source.lang.swift.decl.function.method.static": self = .staticMethod
                case "source.lang.swift.decl.function.method.class": self = .classMethod
                case "source.lang.swift.decl.var.instance": self = .property
                case "source.lang.swift.decl.var.static": self = .staticProperty
                case "source.lang.swift.decl.var.class": self = .classProperty
                case "source.lang.swift.decl.var.global": self = .globalVariable
                case "source.lang.swift.decl.var.local": self = .localVariable
                case "source.lang.swift.decl.var.parameter": self = .parameter
                case "source.lang.swift.decl.typealias": self = .typealias
                case "source.lang.swift.decl.associatedtype": self = .associatedType
                case "source.lang.swift.decl.generic_type_param": self = .genericTypeParam
                case "source.lang.swift.decl.extension": self = .extension
                case "source.lang.swift.decl.enumelement": self = .enumCase
                case "source.lang.swift.decl.function.constructor": self = .initializer
                case "source.lang.swift.decl.function.destructor": self = .deinit
                case "source.lang.swift.decl.function.subscript": self = .subscript
                default:
                    if rawValue.contains("accessor") {
                        self = .accessor
                    } else {
                        self = .unknown
                    }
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
    private let semanticDeadline: Date?
    private let queryExecutor: QueryExecutor?
    
    /// The underlying SourceKit service (uses C API)
    private var service: SourceKitDService?
    
    /// Cache of cursor info queries
    private enum CursorCacheEntry: Sendable {
        case hit(CursorInfo)
        case miss
    }
    private var cursorCache: [Location: CursorCacheEntry] = [:]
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
        self.projectRoot = projectRoot.standardizedFileURL
        self.compilerArguments = compilerArguments
        self.buildContext = SwiftPMBuildContext.load(projectRoot: projectRoot)
        self.sourceFilesByPath = [:]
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
        self.projectRoot = projectRoot.standardizedFileURL
        self.compilerArguments = compilerArguments
        self.buildContext = SwiftPMBuildContext.load(projectRoot: projectRoot)
        self.sourceFilesByPath = [:]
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
        self.projectRoot = projectRoot.standardizedFileURL
        self.compilerArguments = []
        self.buildContext = buildContext
        self.sourceFilesByPath = Dictionary(
            uniqueKeysWithValues: sourceFiles.map {
                ($0.url.standardizedFileURL.path, $0)
            }
        )
        self.semanticDeadline = totalBudget.map { Date().addingTimeInterval($0) }
        self.queryExecutor = queryExecutor
    }
    
    /// Create a SourceKitClient using auto-detected configuration
    public static func create(
        for projectRoot: URL,
        capabilities: SemanticCapabilities,
        sourceFiles: [SourceFile] = [],
        totalBudget: TimeInterval? = nil
    ) throws -> SourceKitClient? {
        // Check if SourceKit is available via C API
        guard capabilities.sourceKitAvailable else {
            return nil
        }
        
        let buildContext = SwiftPMBuildContext.load(projectRoot: projectRoot)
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
        
        // First check cache for all locations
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
    
    /// Clear the query cache
    public func clearCache() {
        cursorCache.removeAll()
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
        var args = [location.file]
        args.append(contentsOf: input.compilerArguments)

        let result: CursorInfoResult
        if let queryExecutor {
            result = try await queryExecutor(
                Int64(input.offset),
                location.file,
                input.sourceText,
                args,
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
                compilerArgs: args,
                timeout: requestTimeout()
            )
        }
        
        // Convert to our CursorInfo type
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
    
    private struct QueryInput {
        let sourceText: String
        let offset: Int
        let compilerArguments: [String]
    }

    private func queryInput(for location: Location) throws -> QueryInput {
        let standardizedPath = URL(fileURLWithPath: location.file).standardizedFileURL.path
        if let sourceFile = sourceFilesByPath[standardizedPath] {
            guard let arguments = buildContext.arguments(for: sourceFile.url) else {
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
                sourceText: sourceFile.source(),
                offset: offset,
                compilerArguments: arguments.compilerArguments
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
        // Check if module is part of this project
        // This is a heuristic - could be improved with build system info
        
        // Check Package.swift for target names
        let packagePath = projectRoot.appendingPathComponent("Package.swift")
        if FileManager.default.fileExists(atPath: packagePath.path) {
            if let content = try? String(contentsOf: packagePath, encoding: .utf8) {
                // Simple check - look for target name in Package.swift
                return content.contains("\"\(moduleName)\"")
            }
        }
        
        // Check if there's a source directory with this name
        let sourcesPath = projectRoot.appendingPathComponent("Sources/\(moduleName)")
        if FileManager.default.fileExists(atPath: sourcesPath.path) {
            return true
        }
        
        return false
    }
    
    private func checkRuntimeAvailability() throws {
        if let disabledReason {
            throw SourceKitError.notAvailable(disabledReason)
        }
        if let semanticDeadline, Date() >= semanticDeadline {
            let reason = "One-second total semantic budget exhausted"
            disabledReason = reason
            throw SourceKitError.timeout
        }
    }

    private func requestTimeout() -> TimeInterval {
        guard let semanticDeadline else { return 1.0 }
        return max(0.001, min(1.0, semanticDeadline.timeIntervalSinceNow))
    }

    private func registerFailure(_ error: Error) {
        consecutiveFailures += 1
        if semanticDeadline.map({ Date() >= $0 }) == true {
            disabledReason = "One-second total semantic budget exhausted"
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
