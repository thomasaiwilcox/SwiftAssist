import Foundation

// MARK: - SourceKit Error Types

/// Errors that can occur when interacting with SourceKit
public enum SourceKitError: Error, Sendable {
    case notLoaded
    case requestFailed(kind: SourceKitDErrorKind, description: String)
    case invalidResponse
    case missingRequiredKey(String)
    case timeout
    case cancelled
}

/// Coordinates the SourceKit callback, timeout, and request-handle lifetime.
/// SourceKit may race an immediate response with handle publication, so every
/// transition is serialized and the continuation is resumed exactly once.
/// SAFETY: All mutable lifecycle state is accessed while `lock` is held. The
/// same lock serializes handle publication, cancellation, and the single
/// continuation resumption.
private final class PendingSourceKitRequest: @unchecked Sendable {
    private let lock = NSLock()
    private let api: SourceKitDAPI
    private var continuation: CheckedContinuation<SKDResponse, Error>?
    private var handle: sourcekitd_request_handle_t?
    private var timeoutTask: Task<Void, Never>?
    private var finished = false
    private var timedOut = false

    init(
        api: SourceKitDAPI,
        continuation: CheckedContinuation<SKDResponse, Error>
    ) {
        self.api = api
        self.continuation = continuation
    }

    func install(handle: sourcekitd_request_handle_t?) {
        guard let handle else { return }
        lock.lock()
        if finished {
            let cancel = timedOut
            lock.unlock()
            if cancel { api.cancel_request(handle) }
            api.request_handle_dispose(handle)
            return
        }
        self.handle = handle
        lock.unlock()
    }

    func install(timeoutTask: Task<Void, Never>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            timeoutTask.cancel()
            return
        }
        self.timeoutTask = timeoutTask
        lock.unlock()
    }

    func receive(_ responsePointer: sourcekitd_response_t?) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            if let responsePointer {
                api.response_dispose(responsePointer)
            }
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let handle = self.handle
        self.handle = nil
        let timeoutTask = self.timeoutTask
        self.timeoutTask = nil
        lock.unlock()

        timeoutTask?.cancel()
        if let handle {
            api.request_handle_dispose(handle)
        }
        guard let responsePointer else {
            continuation?.resume(throwing: SourceKitError.invalidResponse)
            return
        }
        let response = SKDResponse(raw: responsePointer, api: api)
        if response.isError {
            let kind = response.errorKind ?? .failed
            let description = response.errorDescription ?? "Unknown error"
            continuation?.resume(
                throwing: SourceKitError.requestFailed(kind: kind, description: description)
            )
        } else {
            continuation?.resume(returning: response)
        }
    }

    func timeout() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        timedOut = true
        let continuation = self.continuation
        self.continuation = nil
        let handle = self.handle
        self.handle = nil
        timeoutTask = nil
        lock.unlock()

        if let handle {
            api.cancel_request(handle)
            api.request_handle_dispose(handle)
        }
        continuation?.resume(throwing: SourceKitError.timeout)
    }
}

// MARK: - Request Builder

/// Builder for constructing SourceKit request dictionaries
/// SAFETY: @unchecked Sendable is safe because the request is a C pointer that
/// is only mutated during construction and becomes immutable after build().
public final class SourceKitRequestBuilder: @unchecked Sendable {
    private let api: SourceKitDAPI
    private let keys: SourceKitDKeys
    private let request: sourcekitd_request_t

    /// Create a new request builder
    /// Returns nil if the SourceKit request could not be created
    public init?(api: SourceKitDAPI, keys: SourceKitDKeys, requestType: sourcekitd_uid_t) {
        self.api = api
        self.keys = keys

        // Create request with the request type set
        guard let keyRequest = keys.keyRequest,
              let req = api.request_dictionary_create(nil, nil, 0) else {
            return nil
        }

        api.request_dictionary_set_uid(req, keyRequest, requestType)
        self.request = req
    }

    deinit {
        // Note: Don't release here - ownership transfers to send
    }

    /// Set a UID value for a key
    @discardableResult
    public func set(uid value: sourcekitd_uid_t, for key: sourcekitd_uid_t) -> Self {
        api.request_dictionary_set_uid(request, key, value)
        return self
    }

    /// Set a string value for a key
    @discardableResult
    public func set(string value: String, for key: sourcekitd_uid_t) -> Self {
        value.withCString { ptr in
            api.request_dictionary_set_string(request, key, ptr)
        }
        return self
    }

    /// Set an integer value for a key
    @discardableResult
    public func set(int64 value: Int64, for key: sourcekitd_uid_t) -> Self {
        api.request_dictionary_set_int64(request, key, value)
        return self
    }

    /// Set compiler arguments array
    @discardableResult
    public func setCompilerArgs(_ args: [String]) -> Self {
        guard let keyCompilerArgs = keys.keyCompilerArgs else {
            return self
        }

        // The array and dictionary retain their inserted request objects. Keep
        // only those retained references; otherwise every semantic request
        // leaks its compiler-argument strings and intermediate array.
        var stringObjects: [sourcekitd_object_t?] = []
        stringObjects.reserveCapacity(args.count)
        defer {
            for case let object? in stringObjects {
                api.request_release(object)
            }
        }
        for arg in args {
            let stringObj = arg.withCString { ptr -> sourcekitd_object_t? in
                return api.request_string_create(ptr)
            }
            stringObjects.append(stringObj)
        }

        // Create the array with pre-built objects
        guard let argsArray = stringObjects.withUnsafeMutableBufferPointer({ ptr -> sourcekitd_request_t? in
            return api.request_array_create(ptr.baseAddress, args.count)
        }) else {
            return self
        }

        api.request_dictionary_set_value(request, keyCompilerArgs, argsArray)
        api.request_release(argsArray)
        return self
    }

    /// Build and return the request, transferring ownership
    public func build() -> sourcekitd_request_t {
        return request
    }
}

// MARK: - Response Wrapper

/// Wrapper for accessing SourceKit response data
public struct SourceKitResponseValue {
    private let api: SourceKitDAPI
    private let keys: SourceKitDKeys
    private let variant: sourcekitd_variant_t

    init(api: SourceKitDAPI, keys: SourceKitDKeys, variant: sourcekitd_variant_t) {
        self.api = api
        self.keys = keys
        self.variant = variant
    }

    /// Get the variant type
    public var type: SourceKitDVariantType {
        return SourceKitDVariantType(rawValue: api.variant_get_type(variant))
    }

    /// Get a string value for a key
    public func getString(for key: sourcekitd_uid_t) -> String? {
        guard let ptr = api.variant_dictionary_get_string(variant, key) else {
            return nil
        }
        return String(cString: ptr)
    }

    /// Get an int64 value for a key
    public func getInt64(for key: sourcekitd_uid_t) -> Int64 {
        return api.variant_dictionary_get_int64(variant, key)
    }

    /// Get a bool value for a key
    public func getBool(for key: sourcekitd_uid_t) -> Bool {
        return api.variant_dictionary_get_bool(variant, key)
    }

    /// Get a UID value for a key
    public func getUID(for key: sourcekitd_uid_t) -> sourcekitd_uid_t? {
        return api.variant_dictionary_get_uid(variant, key)
    }

    /// Get a nested dictionary value for a key
    public func getValue(for key: sourcekitd_uid_t) -> SourceKitResponseValue {
        let inner = api.variant_dictionary_get_value(variant, key)
        return SourceKitResponseValue(api: api, keys: keys, variant: inner)
    }

    /// Get the raw string from a string variant
    public var stringValue: String? {
        guard type == .string else { return nil }
        guard let ptr = api.variant_string_get_ptr(variant) else { return nil }
        return String(cString: ptr)
    }

    /// Get array count if this is an array variant
    public var arrayCount: Int {
        guard type == .array else { return 0 }
        return api.variant_array_get_count(variant)
    }

    /// Get array element at index
    public func getArrayElement(at index: Int) -> SourceKitResponseValue {
        let element = api.variant_array_get_value(variant, index)
        return SourceKitResponseValue(api: api, keys: keys, variant: element)
    }

    /// Iterate over array elements
    public func forEachArrayElement(_ body: (SourceKitResponseValue) -> Void) {
        let count = arrayCount
        for i in 0..<count {
            body(getArrayElement(at: i))
        }
    }
}

// MARK: - Async Service

/// Async service for making SourceKit requests
/// Uses continuation-based bridging for async/await support
public actor SourceKitDService {
    private var api: SourceKitDAPI?
    private var keys: SourceKitDKeys { SourceKitDKeys.shared }
    private var isInitialized = false

    public init() {}

    /// Initialize the service, loading SourceKit if needed
    public func initialize() async throws {
        guard !isInitialized else { return }

        let loadedAPI = try await SourceKitDLoader.shared.load()
        keys.initialize(with: loadedAPI)
        self.api = loadedAPI
        self.isInitialized = true
    }

    /// Check if the service is available
    public func isAvailable() async -> Bool {
        return await SourceKitDLoader.shared.isAvailable()
    }

    /// Create a cursor info request builder
    public func createCursorInfoRequest() throws -> SourceKitRequestBuilder {
        guard let api = api else { throw SourceKitError.notLoaded }
        guard let requestType = keys.requestCursorInfo else {
            throw SourceKitError.missingRequiredKey("source.request.cursorinfo")
        }
        guard let builder = SourceKitRequestBuilder(api: api, keys: keys, requestType: requestType) else {
            throw SourceKitError.requestFailed(kind: .invalid, description: "Failed to create SourceKit request")
        }
        return builder
    }

    func createIndexSourceRequest() throws -> SourceKitRequestBuilder {
        guard let api else { throw SourceKitError.notLoaded }
        guard let requestType = keys.requestIndexSource else {
            throw SourceKitError.missingRequiredKey("source.request.indexsource")
        }
        guard let builder = SourceKitRequestBuilder(
            api: api,
            keys: keys,
            requestType: requestType
        ) else {
            throw SourceKitError.requestFailed(
                kind: .invalid,
                description: "Failed to create SourceKit index-source request"
            )
        }
        return builder
    }

    func createRelatedIdentifiersRequest() throws -> SourceKitRequestBuilder {
        guard let api else { throw SourceKitError.notLoaded }
        guard let requestType = keys.requestRelatedIdentifiers else {
            throw SourceKitError.missingRequiredKey("source.request.relatedidents")
        }
        guard let builder = SourceKitRequestBuilder(
            api: api,
            keys: keys,
            requestType: requestType
        ) else {
            throw SourceKitError.requestFailed(
                kind: .invalid,
                description: "Failed to create SourceKit related-identifiers request"
            )
        }
        return builder
    }

    /// Send a cancellable asynchronous SourceKit request with a hard timeout.
    public func send(
        _ request: sourcekitd_request_t,
        timeout: TimeInterval = 1.0
    ) async throws -> SKDResponse {
        guard let api = api else { throw SourceKitError.notLoaded }
        let requestBits = Int(bitPattern: request)
        return try await withCheckedThrowingContinuation { continuation in
            // SAFETY: requestBits preserves this live request pointer until it is released below; the guard rejects zero.
            guard let requestPointer = UnsafeMutableRawPointer(bitPattern: requestBits) else {
                continuation.resume(throwing: SourceKitError.invalidResponse)
                return
            }
            let pending = PendingSourceKitRequest(api: api, continuation: continuation)
            let receiver: sourcekitd_response_receiver_t = { response in
                pending.receive(response)
            }
            var handle: sourcekitd_request_handle_t?
            api.send_request(requestPointer, &handle, receiver)
            api.request_release(requestPointer)
            pending.install(handle: handle)

            let nanoseconds = UInt64(max(0.001, timeout) * 1_000_000_000)
            let timeoutTask = Task(priority: .userInitiated) {
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    return
                }
                pending.timeout()
            }
            pending.install(timeoutTask: timeoutTask)
        }
    }

    /// Source-compatible alias retained for existing clients. Requests are now
    /// asynchronous and bounded rather than dispatched around a blocking API.
    public func sendSync(_ request: sourcekitd_request_t) async throws -> SKDResponse {
        try await send(request)
    }

    /// Parse a cursor info response into structured data
    /// Uses string-based parsing via response_description_copy for reliability
    public func parseCursorInfo(_ response: SKDResponse) -> CursorInfoResult {
        guard let description = response.description else {
            return CursorInfoResult()
        }

        return CursorInfoResult.parse(from: description)
    }
}

// MARK: - Response Parser

extension CursorInfoResult {
    private typealias StringFieldSetter = @Sendable (inout Self, String) -> Void

    private static let stringFieldSetters: [String: StringFieldSetter] = [
        "key.name": { $0.name = $1 },
        "key.usr": { $0.usr = $1 },
        "key.typename": { $0.typeName = $1 },
        "key.kind": { $0.kind = $1 },
        "key.filepath": { $0.filePath = $1 },
        "key.modulename": { $0.moduleName = $1 },
        "key.annotated_decl": { $0.annotatedDecl = $1 },
        "key.fully_annotated_decl": { $0.fullyAnnotatedDecl = $1 },
        "key.doc.full_as_xml": { $0.docFullAsXML = $1 }
    ]

    /// Parse cursor info from a SourceKit response description string
    static func parse(from description: String) -> CursorInfoResult {
        var result = CursorInfoResult()

        // Parse key-value pairs from the response format
        // Format: key.name: value, or key.name: "string value"
        let lines = description.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip braces
            guard !trimmed.isEmpty && trimmed != "{" && trimmed != "}" else { continue }

            // Remove trailing comma
            let cleaned = trimmed.hasSuffix(",") ? String(trimmed.dropLast()) : trimmed

            // Split on first colon
            guard let colonIndex = cleaned.firstIndex(of: ":") else { continue }
            let key = String(cleaned[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            var value = String(cleaned[cleaned.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)

            // Remove quotes from string values
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }

            if let setStringField = stringFieldSetters[key] {
                setStringField(&result, value)
                continue
            }

            switch key {
            case "key.line":
                result.line = Int(value)
            case "key.column":
                result.column = Int(value)
            case "key.is_system":
                result.isSystem = (value == "1" || value == "true")
            default:
                break
            }
        }

        return result
    }
}

// MARK: - Result Types

/// Result of a cursor info request
/// SAFETY: @unchecked Sendable is safe because kindUID pointer points to process-lifetime
/// interned strings in SourceKit that are immutable and never deallocated.
public struct CursorInfoResult: @unchecked Sendable {
    public var name: String?
    public var usr: String?
    public var typeName: String?
    public var kind: String?
    /// The UID representing the symbol kind (internal use)
    /// Note: Safe to store as UIDs are interned for the process lifetime
    internal var kindUID: sourcekitd_uid_t?
    public var filePath: String?
    public var line: Int?
    public var column: Int?
    public var moduleName: String?
    public var isSystem: Bool = false
    public var annotatedDecl: String?
    public var fullyAnnotatedDecl: String?
    public var docFullAsXML: String?

    public init() {}

    /// Check if this result has meaningful data
    public var hasData: Bool {
        return name != nil || usr != nil || typeName != nil
    }
}

/// A declaration-bound reference reported by SourceKit's whole-file indexer.
/// Unlike cursor info, index-source omits declaration text and expression type,
/// but resolves every reference in a file with one compiler request.
struct SourceKitIndexReference: Sendable, Equatable {
    let name: String
    let usr: String
    let kind: String
    let line: Int
    let column: Int

    private struct Partial {
        var name: String?
        var usr: String?
        var kind: String?
        var line: Int?
        var column: Int?
    }

    static func parse(_ description: String) -> [Self] {
        var stack: [Partial] = []
        var references: [Self] = []

        for rawLine in description.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "{" {
                stack.append(Partial())
                continue
            }
            if line == "}" || line == "}," {
                if let partial = stack.popLast(),
                   let name = partial.name,
                   let usr = partial.usr,
                   let kind = partial.kind,
                   kind.contains(".ref."),
                   let line = partial.line,
                   let column = partial.column,
                   line > 0,
                   column > 0 {
                    references.append(Self(
                        name: name,
                        usr: usr,
                        kind: kind,
                        line: line,
                        column: column
                    ))
                }
                continue
            }
            guard !stack.isEmpty,
                  let colon = line.firstIndex(of: ":") else {
                continue
            }
            let key = line[..<colon]
            var value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            if value.hasSuffix(",") {
                value.removeLast()
            }
            if value.hasPrefix("\"") && value.hasSuffix("\"") {
                value.removeFirst()
                value.removeLast()
            }
            switch key {
            case "key.name": stack[stack.count - 1].name = value
            case "key.usr": stack[stack.count - 1].usr = value
            case "key.kind": stack[stack.count - 1].kind = value
            case "key.line": stack[stack.count - 1].line = Int(value)
            case "key.column": stack[stack.count - 1].column = Int(value)
            default: break
            }
        }
        return references
    }
}

/// Byte offsets for declarations and references that SourceKit proves belong
/// to the same file-local binding.
struct SourceKitRelatedIdentifiers: Sendable, Equatable {
    let name: String
    let offsets: Set<Int>

    static func parse(_ description: String) -> Self {
        var name = ""
        var offsets = Set<Int>()
        for rawLine in description.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon]
            var value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            if value.hasSuffix(",") {
                value.removeLast()
            }
            switch key {
            case "key.name":
                if value.hasPrefix("\"") && value.hasSuffix("\"") {
                    value.removeFirst()
                    value.removeLast()
                }
                name = value
            case "key.offset":
                if let offset = Int(value), offset >= 0 {
                    offsets.insert(offset)
                }
            default:
                break
            }
        }
        return Self(name: name, offsets: offsets)
    }
}

// MARK: - Convenience Extensions

extension SourceKitDService {
    func indexSource(
        in filePath: String,
        sourceText: String,
        compilerArgs: [String],
        timeout: TimeInterval = 5.0
    ) async throws -> [SourceKitIndexReference] {
        let builder = try createIndexSourceRequest()
        if let keySourceFile = keys.keySourceFile {
            builder.set(string: filePath, for: keySourceFile)
        }
        if let keySourceText = keys.keySourceText {
            builder.set(string: sourceText, for: keySourceText)
        }
        builder.setCompilerArgs(compilerArgs)
        let response = try await send(builder.build(), timeout: timeout)
        return SourceKitIndexReference.parse(response.description ?? "")
    }

    /// Query cursor info at a specific location in a file
    public func cursorInfo(
        at offset: Int64,
        in filePath: String,
        sourceText: String? = nil,
        compilerArgs: [String] = [],
        timeout: TimeInterval = 1.0
    ) async throws -> CursorInfoResult {
        let builder = try createCursorInfoRequest()

        if let keySourceFile = keys.keySourceFile {
            builder.set(string: filePath, for: keySourceFile)
        }

        if let keyOffset = keys.keyOffset {
            builder.set(int64: offset, for: keyOffset)
        }

        if let sourceText = sourceText, let keySourceText = keys.keySourceText {
            builder.set(string: sourceText, for: keySourceText)
        }

        if !compilerArgs.isEmpty {
            builder.setCompilerArgs(compilerArgs)
        }

        let response = try await send(builder.build(), timeout: timeout)
        return parseCursorInfo(response)
    }

    func relatedIdentifiers(
        at offset: Int64,
        in filePath: String,
        sourceText: String,
        compilerArgs: [String],
        timeout: TimeInterval = 1.0
    ) async throws -> SourceKitRelatedIdentifiers {
        let builder = try createRelatedIdentifiersRequest()
        if let keySourceFile = keys.keySourceFile {
            builder.set(string: filePath, for: keySourceFile)
        }
        if let keyOffset = keys.keyOffset {
            builder.set(int64: offset, for: keyOffset)
        }
        if let keySourceText = keys.keySourceText {
            builder.set(string: sourceText, for: keySourceText)
        }
        builder.setCompilerArgs(compilerArgs)
        let response = try await send(builder.build(), timeout: timeout)
        return SourceKitRelatedIdentifiers.parse(response.description ?? "")
    }

}
