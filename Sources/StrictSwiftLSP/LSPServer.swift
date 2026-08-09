import Foundation
import SwiftAssistCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// MARK: - LSP Server Entry Point

@main
struct SwiftAssistLSP {
    static func main() async {
        let executableName = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments {
        case []:
            break
        case ["--version"]:
            write(SwiftAssistVersion.current + "\n", to: .standardOutput)
            return
        case ["--help"], ["-h"]:
            write(usage(executableName: executableName), to: .standardOutput)
            return
        default:
            let renderedArguments = arguments.joined(separator: " ")
            write(
                "Unknown argument: \(renderedArguments)\n\n"
                    + usage(executableName: executableName),
                to: .standardError
            )
            exit(64)
        }

        let server = LSPServer()
        await server.run()
    }

    private static func usage(executableName: String) -> String {
        """
        OVERVIEW: Run the SwiftAssist Language Server over standard input/output

        USAGE: \(executableName)

        OPTIONS:
          --version             Show the version.
          -h, --help            Show help information.

        """
    }

    private static func write(_ message: String, to handle: FileHandle) {
        do {
            try handle.write(contentsOf: Data(message.utf8))
        } catch {
            exit(74)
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
            // best-effort: logging failure cannot be reported recursively by the LSP server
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
                } else {
                    if !isShuttingDown {
                        log("Input stream closed without shutdown handshake.")
                    }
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
                isRunning = false
                break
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
            // best-effort: a failed error response has no further protocol recovery path
            try? await transport.sendError(id: id, code: error.code, message: error.message)
        } catch {
            // best-effort: a failed error response has no further protocol recovery path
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
            await handleDidClose(params: params)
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
              let version = textDocument["version"]?.integerValue else {
            log("Invalid didOpen params")
            return
        }

        // Only handle Swift files
        guard languageId == "swift" else { return }

        let document = OpenDocument(
            uri: uri,
            content: text,
            version: version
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
              let version = textDocument["version"]?.integerValue,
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
            version: version
        )
        openDocuments[uri] = document

        // Debounce: only analyze on save for now
        // In production, we'd want proper debouncing
    }

    private func handleDidClose(params: JSON?) async {
        guard let params = params,
              case .object(let obj) = params,
              case .object(let textDocument) = obj["textDocument"],
              case .string(let uri) = textDocument["uri"] else {
            return
        }

        openDocuments.removeValue(forKey: uri)
        documentViolations.removeValue(forKey: uri)

        do {
            try await publishDiagnostics(uri: uri, diagnostics: [])
        } catch {
            log("Failed to clear diagnostics for \(uri): \(error)")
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
