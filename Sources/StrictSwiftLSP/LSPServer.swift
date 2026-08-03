import Foundation
import SwiftAssistCore

// MARK: - LSP Server Entry Point

@main
struct SwiftAssistLSP {
    static func main() async {
        let server = LSPServer()
        await server.run()
    }
}

private struct LSPThresholdSettings {
    var maxFileLines = 200
    var maxFunctionLines = 50
    var maxCyclomaticComplexity = 10
    var analysisScope: AnalysisScope = .production
    var testPolicy: TestAnalysisPolicy = .relaxed

    mutating func applyNumbers(from values: [String: JSON]) {
        if case .number(let value) = values["maxFileLines"] {
            maxFileLines = Int(value)
        }
        if case .number(let value) = values["maxFunctionLines"] {
            maxFunctionLines = Int(value)
        }
        if case .number(let value) = values["maxCyclomaticComplexity"] {
            maxCyclomaticComplexity = Int(value)
        }
    }

    mutating func applyScope(from values: [String: JSON]) {
        if case .string(let value) = values["analysisScope"],
           let parsed = AnalysisScope(rawValue: value) {
            analysisScope = parsed
        }
        if case .string(let value) = values["testPolicy"],
           let parsed = TestAnalysisPolicy(rawValue: value) {
            testPolicy = parsed
        }
    }
}

private struct LSPConfigurationUpdate {
    let configuration: Configuration
    let summary: String
}

private enum LSPConfigurationParser {
    static func parse(_ settings: [String: JSON]) -> LSPConfigurationUpdate {
        let profile = profile(from: settings)
        let safety = ruleConfiguration(
            "safety", defaultSeverity: .error, settings: settings
        )
        let concurrency = ruleConfiguration(
            "concurrency", defaultSeverity: .error, settings: settings
        )
        let memory = ruleConfiguration(
            "memory", defaultSeverity: .error, settings: settings
        )
        let architecture = ruleConfiguration(
            "architecture", defaultSeverity: .warning, settings: settings
        )
        let complexity = ruleConfiguration(
            "complexity", defaultSeverity: .warning, settings: settings
        )
        let performance = ruleConfiguration(
            "performance", defaultSeverity: .hint, settings: settings
        )
        let excludePaths = stringArray(
            settings["excludePaths"],
            default: ["**/.build/**", "**/*.generated.swift"]
        )
        let useEnhancedRules = bool(settings["useEnhancedRules"], default: false)
        let thresholds = thresholdSettings(from: settings)
        let configuration = Configuration(
            profile: profile,
            rules: RulesConfiguration(
                memory: memory,
                concurrency: concurrency,
                architecture: architecture,
                safety: safety,
                performance: performance,
                complexity: complexity,
                monolith: architecture,
                dependency: architecture
            ),
            include: [],
            exclude: excludePaths,
            advanced: advancedConfiguration(from: thresholds),
            useEnhancedRules: useEnhancedRules
        )
        return LSPConfigurationUpdate(
            configuration: configuration,
            summary: "profile=\(profile), safety=\(safety.severity), " +
                "useEnhancedRules=\(useEnhancedRules), " +
                "maxFileLines=\(thresholds.maxFileLines), " +
                "maxFunctionLines=\(thresholds.maxFunctionLines), " +
                "maxCyclomaticComplexity=\(thresholds.maxCyclomaticComplexity)"
        )
    }

    private static func profile(from settings: [String: JSON]) -> Profile {
        guard case .string(let value) = settings["profile"] else {
            return .critical
        }
        switch value {
        case "standard": return .standard
        case "apple-app": return .appleApp
        case "server": return .server
        case "library": return .library
        case "critical": return .critical
        default: return .critical
        }
    }

    private static func ruleConfiguration(
        _ category: String,
        defaultSeverity: DiagnosticSeverity,
        settings: [String: JSON]
    ) -> RuleConfiguration {
        guard case .object(let rules) = settings["rules"],
              case .object(let categorySettings) = rules[category] else {
            return RuleConfiguration(severity: defaultSeverity)
        }
        let enabled = bool(categorySettings["enabled"], default: true)
        let severity: DiagnosticSeverity
        if case .string(let value) = categorySettings["severity"] {
            severity = DiagnosticSeverity(rawValue: value) ?? defaultSeverity
        } else {
            severity = defaultSeverity
        }
        return RuleConfiguration(severity: severity, enabled: enabled)
    }

    private static func thresholdSettings(
        from settings: [String: JSON]
    ) -> LSPThresholdSettings {
        var result = LSPThresholdSettings()
        if case .object(let nested) = settings["thresholds"] {
            result.applyNumbers(from: nested)
        }
        result.applyNumbers(from: settings)
        result.applyScope(from: settings)
        return result
    }

    private static func advancedConfiguration(
        from settings: LSPThresholdSettings
    ) -> AdvancedConfiguration {
        AdvancedConfiguration(
            ruleSettings: [:],
            conditionalSettings: [],
            thresholds: ThresholdConfiguration(
                maxCyclomaticComplexity: settings.maxCyclomaticComplexity,
                maxMethodLength: settings.maxFunctionLines,
                maxTypeComplexity: 100,
                maxNestingDepth: 4,
                maxParameterCount: 5,
                maxPropertyCount: 20,
                maxFileLength: settings.maxFileLines
            ),
            performanceSettings: PerformanceConfiguration(),
            scopeSettings: ScopeConfiguration(
                scope: settings.analysisScope,
                testPolicy: settings.testPolicy
            )
        )
    }

    private static func stringArray(_ value: JSON?, default fallback: [String]) -> [String] {
        guard case .array(let values) = value else {
            return fallback
        }
        return values.compactMap {
            guard case .string(let string) = $0 else { return nil }
            return string
        }
    }

    private static func bool(_ value: JSON?, default fallback: Bool) -> Bool {
        guard case .bool(let bool) = value else { return fallback }
        return bool
    }
}

private struct LSPHoverRequest {
    let uri: String
    let sourceLine: Int

    init?(_ params: JSON?) {
        guard case .object(let object) = params,
              case .object(let textDocument) = object["textDocument"],
              case .string(let uri) = textDocument["uri"],
              case .object(let position) = object["position"],
              case .number(let line) = position["line"],
              case .number = position["character"] else {
            return nil
        }
        self.uri = uri
        self.sourceLine = Int(line) + 1
    }
}

private enum LSPHoverRenderer {
    private static let ruleDisplayNames: [String: String] = [
        "force-unwrap": "Force Unwrap",
        "force-try": "Force Try",
        "fatal-error": "Fatal Error Usage",
        "print-in-production": "Print in Production",
        "mutable-static": "Mutable Static Property",
        "non-sendable-capture": "Non-Sendable Capture",
        "unstructured-task": "Unstructured Task",
        "actor-isolation": "Actor Isolation",
        "data-race": "Potential Data Race",
        "layered-dependencies": "Layer Dependency Violation",
        "circular-dependency": "Circular Dependency",
        "god-class": "God Class",
        "global-state": "Global State Access",
        "escaping-reference": "Escaping Reference",
        "exclusive-access": "Exclusive Access Violation",
        "cyclomatic-complexity": "High Cyclomatic Complexity",
        "nesting-depth": "Excessive Nesting",
        "function-length": "Function Too Long",
        "module-boundary": "Module Boundary Violation",
        "import-direction": "Import Direction Violation",
        "repeated-allocation": "Repeated Allocation",
        "large-value-type": "Large Value Type",
        "arc-churn": "ARC Churn",
        "hot-path-validation": "Hot Path Issue",
    ]

    private static let categoryDisplayNames: [String: String] = [
        "safety": "🛡️ Safety",
        "concurrency": "⚡ Concurrency",
        "architecture": "🏛️ Architecture",
        "memory": "💾 Memory",
        "complexity": "🔀 Complexity",
        "performance": "🚀 Performance",
    ]

    static func markdown(for violation: Violation) -> String {
        let ruleName = ruleDisplayNames[violation.ruleId] ??
            violation.ruleId.replacingOccurrences(of: "_", with: " ").capitalized
        let categoryName = categoryDisplayNames[violation.category.rawValue] ??
            violation.category.rawValue
        let severity = severityPresentation(for: violation.severity)
        var markdown = "## \(severity.emoji) \(ruleName)\n\n"
        markdown += "**Category:** \(categoryName)  •  **Severity:** \(severity.name)\n\n"
        markdown += "---\n\n\(violation.message)\n\n"
        appendSuggestedFixes(violation.suggestedFixes, to: &markdown)
        appendStructuredFixes(violation.structuredFixes, to: &markdown)
        appendContext(violation.context, to: &markdown)
        return markdown
    }

    private static func severityPresentation(
        for severity: DiagnosticSeverity
    ) -> (emoji: String, name: String) {
        switch severity {
        case .error: return ("🔴", "Error")
        case .warning: return ("🟡", "Warning")
        case .hint: return ("💡", "Hint")
        case .info: return ("ℹ️", "Info")
        }
    }

    private static func appendSuggestedFixes(_ fixes: [String], to markdown: inout String) {
        guard !fixes.isEmpty else { return }
        markdown += "### Suggested Fixes\n\n"
        for fix in fixes {
            markdown += "- \(fix)\n"
        }
        markdown += "\n"
    }

    private static func appendStructuredFixes(
        _ fixes: [StructuredFix],
        to markdown: inout String
    ) {
        guard !fixes.isEmpty else { return }
        markdown += "### Review-Required Suggestions\n\n"
        for fix in fixes {
            markdown += "- **\(fix.title)**"
            if let description = fix.description {
                markdown += ": \(description)"
            }
            markdown += "\n"
        }
        markdown += "\n_SwiftAssist does not automatically apply these suggestions._\n"
    }

    private static func appendContext(_ context: [String: String], to markdown: inout String) {
        guard !context.isEmpty else { return }
        markdown += "\n### Context\n\n"
        for (key, value) in context.sorted(by: { $0.key < $1.key }) {
            markdown += "- **\(key):** \(value)\n"
        }
    }
}

// MARK: - LSP Server

/// Language Server Protocol implementation for SwiftAssist.
actor LSPServer {
    private var transport: JSONRPCTransport
    private var isRunning = true
    private var isInitialized = false
    private var isShuttingDown = false

    // Document management
    private var openDocuments: [String: OpenDocument] = [:]

    // Store violations per document for hover lookup
    private var documentViolations: [String: [Violation]] = [:]
    
    /// Log a message to stderr in a thread-safe way
    private func log(_ message: String) {
        if let data = (message + "\n").data(using: .utf8) {
            try? FileHandle.standardError.write(contentsOf: data)
        }
    }
    
    private var isReadyForAnalysis = false
    private var workspaceRoot = URL(
        fileURLWithPath: FileManager.default.currentDirectoryPath
    ).standardizedFileURL
    /// LSP configuration - no include filters since editor explicitly opens files
    private var configuration: Configuration = Configuration(
        profile: .critical,
        rules: RulesConfiguration(
            memory: RuleConfiguration(severity: .error),
            concurrency: RuleConfiguration(severity: .error),
            architecture: RuleConfiguration(severity: .error),
            safety: RuleConfiguration(severity: .error),
            performance: RuleConfiguration(severity: .warning),
            complexity: RuleConfiguration(severity: .error),
            monolith: RuleConfiguration(severity: .error),
            dependency: RuleConfiguration(severity: .error)
        ),
        include: [],  // Empty = include all files
        exclude: ["**/.build/**", "**/*.generated.swift"]
    )
    
    /// Apply configuration from VS Code settings.
    private func applyConfiguration(_ settings: [String: JSON]) {
        log("Applying configuration from VS Code settings")
        let update = LSPConfigurationParser.parse(settings)
        configuration = update.configuration
        log("Configuration applied: \(update.summary)")
    }
    /// Handle workspace/didChangeConfiguration notification
    private func handleDidChangeConfiguration(params: JSON?) async {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let settings) = obj["settings"],
              case .object(let swiftassist) = settings["swiftassist"] ?? settings["strictswift"] else {
            return
        }
        
        applyConfiguration(swiftassist)
        
        // Re-analyze all open documents
        for (_, document) in openDocuments {
            await analyzeAndPublishDiagnostics(for: document)
        }
    }
    
    init() {
        self.transport = JSONRPCTransport(
            input: FileHandle.standardInput,
            output: FileHandle.standardOutput
        )
    }
    
    func run() async {
        log("SwiftAssist LSP Server starting...")
        
        while isRunning {
            do {
                if let message = try await transport.readMessage() {
                    await handleMessage(message)
                } else if isShuttingDown {
                    // EOF received during shutdown - this is expected
                    isRunning = false
                    break
                }
            } catch {
                if isShuttingDown {
                    // Errors during shutdown are expected (stream closed)
                    isRunning = false
                    break
                }
                log("Error reading message: \(error)")
                // Don't crash on read errors, just continue
            }
        }
        
        log("SwiftAssist LSP Server stopped.")
    }
    
    // MARK: - Message Handling
    
    private func handleMessage(_ message: JSONRPCMessage) async {
        switch message {
        case .request(let id, let method, let params):
            await handleRequest(id: id, method: method, params: params)
        case .notification(let method, let params):
            await handleNotification(method: method, params: params)
        case .response:
            // We don't expect responses from the client in this direction
            break
        }
    }
    
    private func handleRequest(id: RequestID, method: String, params: JSON?) async {
        log("Received request: \(method)")
        
        do {
            let result: JSON
            
            switch method {
            case "initialize":
                result = try handleInitialize(params: params)
            case "shutdown":
                result = handleShutdown()
            case "textDocument/codeAction":
                result = await handleCodeAction(params: params)
            case "textDocument/hover":
                result = await handleHover(params: params)
            default:
                throw LSPError.methodNotFound(method)
            }
            
            try await transport.sendResponse(id: id, result: result)
        } catch let error as LSPError {
            try? await transport.sendError(id: id, code: error.code, message: error.message)
        } catch {
            try? await transport.sendError(id: id, code: -32603, message: error.localizedDescription)
        }
    }
    
    private func handleNotification(method: String, params: JSON?) async {
        log("Received notification: \(method)")
        
        switch method {
        case "initialized":
            handleInitialized()
        case "exit":
            await handleExit()
        case "textDocument/didOpen":
            await handleDidOpen(params: params)
        case "textDocument/didChange":
            await handleDidChange(params: params)
        case "textDocument/didClose":
            handleDidClose(params: params)
        case "textDocument/didSave":
            await handleDidSave(params: params)
        case "workspace/didChangeConfiguration":
            await handleDidChangeConfiguration(params: params)
        default:
            log("Unhandled notification: \(method)")
        }
    }
    
    // MARK: - Lifecycle Methods
    
    private func handleInitialize(params: JSON?) throws -> JSON {
        guard !isInitialized else {
            throw LSPError.invalidRequest("Server already initialized")
        }
        
        isInitialized = true
        
        // Parse workspace identity and initialization options.
        if let params = params, case .object(let paramsObj) = params {
            if case .string(let rootURI) = paramsObj["rootUri"],
               let rootURL = URL(string: rootURI),
               rootURL.isFileURL {
                workspaceRoot = rootURL.standardizedFileURL
            } else if case .string(let rootPath) = paramsObj["rootPath"] {
                workspaceRoot = URL(fileURLWithPath: rootPath).standardizedFileURL
            }
            if case .object(let initOptions) = paramsObj["initializationOptions"] {
                applyConfiguration(initOptions)
            }
        }
        
        // Return server capabilities
        return .object([
            "capabilities": .object([
                "textDocumentSync": .object([
                    "openClose": .bool(true),
                    "change": .number(1), // Full sync
                    "save": .object([
                        "includeText": .bool(true)
                    ])
                ]),
                "codeActionProvider": .object([
                    "codeActionKinds": .array([
                        .string("quickfix"),
                        .string("refactor")
                    ])
                ]),
                "hoverProvider": .bool(true)
            ]),
            "serverInfo": .object([
                "name": .string("SwiftAssist LSP"),
                "version": .string(SwiftAssistVersion.current)
            ])
        ])
    }
    
    private func handleInitialized() {
        log("Server initialized successfully")
        isReadyForAnalysis = true
    }
    
    private func handleShutdown() -> JSON {
        log("Shutdown requested")
        isShuttingDown = true
        return .null
    }
    
    private func handleExit() async {
        log("Exit notification received")
        isRunning = false
        isShuttingDown = true
        // Mark the transport as shutdown to prevent further writes
        await transport.shutdown()
        // Let the run loop exit gracefully instead of calling exit() abruptly
        // The process will terminate when run() returns
    }
    
    // MARK: - Document Sync
    
    private func handleDidOpen(params: JSON?) async {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let textDocument) = obj["textDocument"],
              case .string(let uri) = textDocument["uri"],
              case .string(let text) = textDocument["text"],
              case .string(let languageId) = textDocument["languageId"],
              case .number(let version) = textDocument["version"] else {
            log("Invalid didOpen params")
            return
        }
        
        // Only handle Swift files
        guard languageId == "swift" else { return }
        
        let document = OpenDocument(
            uri: uri,
            content: text,
            version: Int(version)
        )
        openDocuments[uri] = document
        
        // Analyze and publish diagnostics
        await analyzeAndPublishDiagnostics(for: document)
    }
    
    private func handleDidChange(params: JSON?) async {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let textDocument) = obj["textDocument"],
              case .string(let uri) = textDocument["uri"],
              case .number(let version) = textDocument["version"],
              case .array(let changes) = obj["contentChanges"] else {
            log("Invalid didChange params")
            return
        }
        
        // For full sync, take the last change
        guard case .object(let lastChange) = changes.last,
              case .string(let text) = lastChange["text"] else {
            return
        }
        
        let document = OpenDocument(
            uri: uri,
            content: text,
            version: Int(version)
        )
        openDocuments[uri] = document
        
        // Debounce: only analyze on save for now
        // In production, we'd want proper debouncing
    }
    
    private func handleDidClose(params: JSON?) {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let textDocument) = obj["textDocument"],
              case .string(let uri) = textDocument["uri"] else {
            return
        }
        
        openDocuments.removeValue(forKey: uri)
        
        // Fire-and-forget: Clear diagnostics for closed document (non-blocking)
        Task {
            try? await publishDiagnostics(uri: uri, diagnostics: [])
        }
    }
    
    private func handleDidSave(params: JSON?) async {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let textDocument) = obj["textDocument"],
              case .string(let uri) = textDocument["uri"] else {
            return
        }
        
        // Update content if included
        if case .string(let text) = obj["text"] {
            if var document = openDocuments[uri] {
                document.content = text
                document.version += 1
                openDocuments[uri] = document
            }
        }
        
        // Analyze on save
        if let document = openDocuments[uri] {
            await analyzeAndPublishDiagnostics(for: document)
        }
    }
    
    // MARK: - Code Actions
    
    private func handleCodeAction(params: JSON?) async -> JSON {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let textDocument) = obj["textDocument"],
              case .string(let uri) = textDocument["uri"],
              case .object(_) = obj["range"],
              case .object(let contextObj) = obj["context"] else {
            log("Code action: invalid params")
            return .array([])
        }
        
        guard openDocuments[uri] != nil else {
            log("Code action: document not found")
            return .array([])
        }
        
        // Get diagnostics from context
        guard case .array(let diagnostics) = contextObj["diagnostics"] else {
            log("Code action: no diagnostics in context")
            return .array([])
        }
        
        log("Code action: processing \(diagnostics.count) diagnostics")
        
        var codeActions: [JSON] = []
        
        // Find fixes for each diagnostic
        for diagnostic in diagnostics {
            guard case .object(let diagObj) = diagnostic else {
                continue
            }
            
            // Check if we have data with fixes
            if case .object(let data) = diagObj["data"],
               case .array(let fixes) = data["fixes"] {
                
                for fix in fixes {
                    guard case .object(let fixObj) = fix,
                          case .string(let title) = fixObj["title"],
                          case .array(let edits) = fixObj["edits"] else {
                        continue
                    }
                    
                    // Convert to workspace edit
                    var textEdits: [JSON] = []
                    for edit in edits {
                        guard case .object(let editObj) = edit,
                              case .object(let rangeObj) = editObj["range"],
                              case .string(let newText) = editObj["newText"] else {
                            continue
                        }
                        
                        textEdits.append(.object([
                            "range": .object(rangeObj),
                            "newText": .string(newText)
                        ]))
                    }
                    
                    let action: JSON = .object([
                        "title": .string(title),
                        "kind": .string("quickfix"),
                        "diagnostics": .array([diagnostic]),
                        "edit": .object([
                            "changes": .object([
                                uri: .array(textEdits)
                            ])
                        ])
                    ])
                    
                    codeActions.append(action)
                }
            } else {
                // Log what we do have
                if case .string(_) = diagObj["code"] {
                    // diagnostic code available
                }
            }
        }
        
        return .array(codeActions)
    }
    
    // MARK: - Hover
    
    private func handleHover(params: JSON?) async -> JSON {
        guard let request = LSPHoverRequest(params),
              openDocuments[request.uri] != nil,
              let violation = documentViolations[request.uri]?.first(where: {
                  $0.location.line == request.sourceLine
              }) else {
            return .null
        }
        return .object([
            "contents": .object([
                "kind": .string("markdown"),
                "value": .string(LSPHoverRenderer.markdown(for: violation))
            ])
        ])
    }
    // MARK: - Analysis
    
    private func analyzeAndPublishDiagnostics(for document: OpenDocument) async {
        guard isReadyForAnalysis else { return }
        
        // Convert URI to file path
        guard let url = URL(string: document.uri),
              url.scheme == "file" else {
            // Invalid URI
            return
        }
        
        do {
            // Write content to a temporary file for analysis
            let tempDir = FileManager.default.temporaryDirectory
            let tempFile = tempDir.appendingPathComponent(UUID().uuidString + ".swift")
            try document.content.write(to: tempFile, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: tempFile) }
            
            // Classify using the real document path, then analyze the unsaved
            // bytes with that authoritative role.
            let classification = try SourceRoleClassifier(
                projectRoot: workspaceRoot,
                mappings: configuration.advanced.scopeSettings.roleMappings
            ).classify(url)
            let documentAnalyzer = Analyzer(
                configuration: configuration,
                projectRoot: workspaceRoot,
                sourceRole: classification.role
            )
            let violations = try await documentAnalyzer.analyze(paths: [tempFile.path])
            
            // Convert violations to LSP diagnostics
            var diagnostics: [JSON] = []
            for violation in violations {
                let diagnostic = convertViolationToDiagnostic(violation)
                diagnostics.append(diagnostic)
            }
            
            // Store violations for hover lookup
            documentViolations[document.uri] = violations
            
            try await publishDiagnostics(uri: document.uri, diagnostics: diagnostics)
        } catch {
            // Analysis error - log for debugging
            log("Document analysis failed for \(document.uri): \(error)")
        }
    }
    
    private func convertViolationToDiagnostic(_ violation: Violation) -> JSON {
        let severity: Int
        switch violation.severity {
        case .error: severity = 1
        case .warning: severity = 2
        case .hint: severity = 4
        case .info: severity = 3
        }
        
        // Expose only behavior-equivalent fixes that are explicitly allowlisted.
        // The v3 allowlist is empty, so review-required suggestions never become
        // executable editor actions.
        var fixesArray: [JSON] = []
        for fix in violation.structuredFixes.filter(AutomaticFixPolicy.canApply) {
            var editsArray: [JSON] = []
            for edit in fix.edits {
                let editJSON: JSON = .object([
                    "range": .object([
                        "start": .object([
                            "line": .number(Double(edit.range.startLine - 1)),
                            "character": .number(Double(edit.range.startColumn - 1))
                        ]),
                        "end": .object([
                            "line": .number(Double(edit.range.endLine - 1)),
                            "character": .number(Double(edit.range.endColumn - 1))
                        ])
                    ]),
                    "newText": .string(edit.newText)
                ])
                editsArray.append(editJSON)
            }
            
            let fixJSON: JSON = .object([
                "title": .string(fix.title),
                "edits": .array(editsArray)
            ])
            fixesArray.append(fixJSON)
        }
        
        let rangeJSON: JSON = .object([
            "start": .object([
                "line": .number(Double(violation.location.line - 1)),
                "character": .number(Double(violation.location.column - 1))
            ]),
            "end": .object([
                "line": .number(Double(violation.location.line - 1)),
                "character": .number(Double(violation.location.column + 10))
            ])
        ])
        
        return .object([
            "range": rangeJSON,
            "severity": .number(Double(severity)),
            "source": .string("swiftassist"),
            "code": .string(violation.ruleId),
            "message": .string(violation.message),
            "data": .object([
                "fixes": .array(fixesArray)
            ])
        ])
    }
    
    private func publishDiagnostics(uri: String, diagnostics: [JSON]) async throws {
        let notification: JSON = .object([
            "uri": .string(uri),
            "diagnostics": .array(diagnostics)
        ])
        
        try await transport.sendNotification(method: "textDocument/publishDiagnostics", params: notification)
    }
}

// MARK: - Open Document

struct OpenDocument {
    let uri: String
    var content: String
    var version: Int
}

// MARK: - LSP Errors

enum LSPError: Error {
    case methodNotFound(String)
    case invalidRequest(String)
    case invalidParams(String)
    case internalError(String)
    
    var code: Int {
        switch self {
        case .methodNotFound: return -32601
        case .invalidRequest: return -32600
        case .invalidParams: return -32602
        case .internalError: return -32603
        }
    }
    
    var message: String {
        switch self {
        case .methodNotFound(let method): return "Method not found: \(method)"
        case .invalidRequest(let msg): return "Invalid request: \(msg)"
        case .invalidParams(let msg): return "Invalid params: \(msg)"
        case .internalError(let msg): return "Internal error: \(msg)"
        }
    }
}
