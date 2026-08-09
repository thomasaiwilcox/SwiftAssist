import Foundation
import SwiftSyntax

public enum CompilerResolvedCallExportError: Error, LocalizedError, Equatable {
    case unavailable(String)
    case incomplete(path: String, line: Int, column: Int, reason: String)
    case invalidSource(String)

    public var errorDescription: String? {
        switch self {
        case let .unavailable(reason):
            "Resolved-call export is unavailable: \(reason)"
        case let .incomplete(path, line, column, reason):
            "Resolved-call export is incomplete at \(path):\(line):\(column): \(reason)"
        case let .invalidSource(reason):
            "Invalid resolved-call export source: \(reason)"
        }
    }
}

/// Produces a complete, hash-bound export of compiler-proven
/// `main-actor-blocking` and `critical-section-await` calls. It deliberately
/// refuses to claim completeness when syntax leads cannot be resolved to the
/// exact declarations and control-flow facts required by either rule.
public enum CompilerResolvedCallExporter {
    private static let mainActorUSR = "s:ScM"
    private static let compilerAdaptedMainActorClosureOwners: Set<String> = [
        "s:So10XCTestCaseC0A0E16addTeardownBlockyyyyYaYbKcF",
    ]

    public static func export(
        projectRoot: URL,
        sourceFiles: [SourceFile],
        buildPath: URL? = nil
    ) async throws -> CompilerResolvedCallArtifact {
        let sources = try validatedSources(sourceFiles, projectRoot: projectRoot)
        let capabilities = SemanticCapabilityDetector(
            projectRoot: projectRoot,
            buildPath: buildPath
        ).detect()
        guard capabilities.sourceKitAvailable else {
            throw CompilerResolvedCallExportError.unavailable("SourceKit is not available")
        }
        guard let swiftVersion = capabilities.swiftVersion,
              !swiftVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let buildFingerprint = capabilities.buildMetadataFingerprint
        else {
            throw CompilerResolvedCallExportError.unavailable(
                "Swift version or hashable SwiftPM build metadata is unavailable"
            )
        }
        guard let client = try SourceKitClient.create(
            for: projectRoot,
            capabilities: capabilities,
            buildPath: buildPath,
            sourceFiles: sources
        ) else {
            throw CompilerResolvedCallExportError.unavailable("SourceKit client creation failed")
        }
        guard await client.hasCompleteBuildContext else {
            let uncovered = await client.sourcePathsWithoutBuildContext
            throw CompilerResolvedCallExportError.unavailable(
                "selected build metadata does not cover: \(uncovered.joined(separator: ", "))"
            )
        }
        do {
            try await client.preflight()
        } catch {
            throw CompilerResolvedCallExportError.unavailable(
                "SourceKit preflight failed: \(error.localizedDescription)"
            )
        }

        let candidates = try collectCandidates(sources, projectRoot: projectRoot)
        let criticalSections = try CriticalSectionAwaitExporter.collect(
            sources,
            projectRoot: projectRoot
        )
        let activeConditionalReferences: Set<SourceKitClient.Location>
        do {
            activeConditionalReferences = try await activeReferenceLocations(
                in: criticalSections.conditionalSourcePaths,
                client: client
            )
        } catch {
            throw CompilerResolvedCallExportError.unavailable(
                "SourceKit active-reference indexing failed: \(error.localizedDescription)"
            )
        }
        let primaryLocations = Array(Set(
            candidates.flatMap { [$0.callLocation] + $0.isolationContexts.map(\.location) } +
                criticalSections.primaryQueryLocations(
                    activeReferenceLocations: activeConditionalReferences
                )
        ))
        var resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo]
        do {
            resolutions = try await client.batchCursorInfo(locations: primaryLocations)
            let secondaryLocations = try criticalSections.secondaryQueryLocations(
                primaryResolutions: resolutions,
                activeReferenceLocations: activeConditionalReferences
            )
            let secondary = try await client.batchCursorInfo(locations: secondaryLocations)
            resolutions.merge(secondary) { _, newest in newest }
        } catch {
            if let exportError = error as? CompilerResolvedCallExportError {
                throw exportError
            }
            throw CompilerResolvedCallExportError.unavailable(
                "SourceKit query failed: \(error.localizedDescription)"
            )
        }
        let health = await client.runtimeHealth
        if let reason = health.degradationReason {
            throw CompilerResolvedCallExportError.unavailable(
                "SourceKit degraded during export: \(reason)"
            )
        }
        return try buildArtifact(
            projectRoot: projectRoot,
            sourceFiles: sources,
            candidates: candidates,
            criticalSections: criticalSections,
            activeConditionalReferences: activeConditionalReferences,
            resolutions: resolutions,
            swiftVersion: swiftVersion,
            buildMetadataSHA256: buildFingerprint
        )
    }

    struct Candidate {
        let source: SourceFile
        let relativePath: String
        let callLocation: SourceKitClient.Location
        let isolationContexts: [IsolationContext]
        let findingLocation: Location
        let info: BlockingCallInfo
        let matchedConstruct: String

        var contextLocation: SourceKitClient.Location {
            isolationContexts[0].location
        }
    }

    struct IsolationContext {
        enum Kind: Equatable {
            case declaration
            case closureParameter
            case explicitAttribute
        }

        let kind: Kind
        let location: SourceKitClient.Location
    }

    static func collectCandidates(
        _ sourceFiles: [SourceFile],
        projectRoot: URL
    ) throws -> [Candidate] {
        var candidates: [Candidate] = []
        for source in sourceFiles {
            let relativePath = try relativePath(of: source.url, projectRoot: projectRoot)
            let collector = ResolvedCallCandidateCollector(
                source: source,
                relativePath: relativePath
            )
            collector.walk(source.tree)
            if let failure = collector.failure {
                throw failure
            }
            candidates.append(contentsOf: collector.candidates)
        }
        return candidates.sorted(by: candidateOrdering)
    }

    static func buildArtifact(
        projectRoot: URL,
        sourceFiles: [SourceFile],
        candidates: [Candidate],
        criticalSections: CriticalSectionAwaitExporter.Model = .empty,
        activeConditionalReferences: Set<SourceKitClient.Location> = [],
        resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo],
        swiftVersion: String,
        buildMetadataSHA256: String
    ) throws -> CompilerResolvedCallArtifact {
        var calls: [CompilerResolvedCall] = []
        for candidate in candidates {
            guard let call = resolutions[candidate.callLocation] else {
                throw incomplete(candidate, reason: "SourceKit did not resolve the call declaration")
            }
            guard isKnownBlockingAPI(call, family: candidate.info.family) else {
                continue
            }
            let isolation = try resolvedIsolation(of: candidate, resolutions: resolutions)
            guard isolation.isMainActor else {
                continue
            }
            guard let callUSR = call.usr, !callUSR.isEmpty else {
                throw incomplete(candidate, reason: "resolved blocking API has no declaration USR")
            }
            calls.append(
                CompilerResolvedCall(
                    ruleId: "main-actor-blocking",
                    declarationUSR: callUSR,
                    message: "Blocking call '\(candidate.info.name)' in MainActor-isolated code",
                    file: candidate.relativePath,
                    line: candidate.findingLocation.line,
                    column: candidate.findingLocation.column,
                    matchedConstruct: candidate.matchedConstruct,
                    supportingContext: [
                        "blockingAPIFamily": candidate.info.family.rawValue,
                        "isMainActorIsolated": "true",
                        "knownBlockingAPI": "true",
                        "sourceKitDeclaration": call.declaration ?? "",
                        "sourceKitModule": call.moduleName ?? "",
                        "isolationDeclarationUSR": isolation.declarationUSR,
                    ]
                )
            )
        }
        try calls.append(contentsOf: criticalSections.resolvedCalls(
            resolutions: resolutions,
            activeReferenceLocations: activeConditionalReferences
        ))

        let sources = try sourceFiles.map { source in
            try CompilerEvidenceSource(
                path: relativePath(of: source.url, projectRoot: projectRoot),
                sha256: source.contentSHA256
            )
        }.sorted { $0.path < $1.path }
        return CompilerResolvedCallArtifact(
            provenance: CompilerResolvedCallExportProvenance(
                swiftVersion: swiftVersion,
                buildMetadataSHA256: buildMetadataSHA256
            ),
            sources: sources,
            coveredRuleIds: ["critical-section-await", "main-actor-blocking"],
            calls: calls.sorted(by: callOrdering)
        )
    }

    private static func validatedSources(
        _ sourceFiles: [SourceFile],
        projectRoot: URL
    ) throws -> [SourceFile] {
        guard !sourceFiles.isEmpty else {
            throw CompilerResolvedCallExportError.invalidSource("at least one source is required")
        }
        let sorted = sourceFiles.sorted { $0.url.path < $1.url.path }
        guard Set(sorted.map(\.url.standardizedFileURL.path)).count == sorted.count else {
            throw CompilerResolvedCallExportError.invalidSource("source paths must be unique")
        }
        for source in sorted {
            _ = try relativePath(of: source.url, projectRoot: projectRoot)
        }
        return sorted
    }

    private static func activeReferenceLocations(
        in sourcePaths: Set<String>,
        client: SourceKitClient
    ) async throws -> Set<SourceKitClient.Location> {
        var locations: Set<SourceKitClient.Location> = []
        for path in sourcePaths.sorted() {
            let references = try await client.indexedReferences(in: path)
            locations.formUnion(references.map {
                SourceKitClient.Location(file: path, line: $0.line, column: $0.column)
            })
        }
        return locations
    }

    private static func relativePath(of url: URL, projectRoot: URL) throws -> String {
        let root = projectRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let source = url.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard source.hasPrefix(prefix) else {
            throw CompilerResolvedCallExportError.invalidSource(
                "'\(source)' is outside project root '\(root)'"
            )
        }
        return String(source.dropFirst(prefix.count))
    }

    private static func isMainActorIsolated(_ info: SourceKitClient.CursorInfo) -> Bool {
        guard let declaration = info.declaration else { return false }
        return declaration.contains("usr=\"\(mainActorUSR)\"") ||
            declaration.contains("usr=\\\"\(mainActorUSR)\\\"")
    }

    private struct ResolvedIsolation {
        let isMainActor: Bool
        let declarationUSR: String
    }

    private enum ClosureIsolationEffect {
        case inherit
        case mainActor
        case nonisolated
    }

    private static func resolvedIsolation(
        of candidate: Candidate,
        resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo]
    ) throws -> ResolvedIsolation {
        guard let declarationContext = candidate.isolationContexts.first,
              declarationContext.kind == .declaration,
              let declaration = resolutions[declarationContext.location]
        else {
            throw incomplete(candidate, reason: "SourceKit did not resolve the enclosing declaration")
        }
        var isMainActor = isMainActorIsolated(declaration)
        var isolationUSR = declaration.usr ?? ""
        for context in candidate.isolationContexts.dropFirst() {
            guard let info = resolutions[context.location] else {
                throw incomplete(candidate, reason: "SourceKit did not resolve a closure isolation context")
            }
            let effect: ClosureIsolationEffect
            switch context.kind {
            case .declaration:
                throw incomplete(candidate, reason: "closure isolation context order is invalid")
            case .closureParameter:
                effect = try closureParameterIsolation(info, candidate: candidate)
            case .explicitAttribute:
                effect = try explicitClosureAttributeIsolation(info, candidate: candidate)
            }
            switch effect {
            case .inherit:
                break
            case .mainActor:
                isMainActor = true
                isolationUSR = mainActorUSR
            case .nonisolated:
                isMainActor = false
                isolationUSR = info.usr ?? ""
            }
        }
        return ResolvedIsolation(isMainActor: isMainActor, declarationUSR: isolationUSR)
    }

    private static func closureParameterIsolation(
        _ info: SourceKitClient.CursorInfo,
        candidate: Candidate
    ) throws -> ClosureIsolationEffect {
        guard let typeName = info.typeName,
              let parameters = finalFunctionParameterTypes(in: typeName)
        else {
            throw incomplete(candidate, reason: "resolved closure owner has no parseable callable type")
        }
        let closureParameters = parameters.filter(containsTopLevelArrow)
        guard closureParameters.count == 1, let closureType = closureParameters.first else {
            throw incomplete(
                candidate,
                reason: "resolved closure owner does not have exactly one unambiguous closure parameter"
            )
        }
        let attributes = typeAttributes(in: closureType)
        let supported = Set(["@MainActor", "@Sendable", "@escaping", "@autoclosure", "@isolated", "@convention"])
        guard attributes.allSatisfy(supported.contains) else {
            throw incomplete(candidate, reason: "closure parameter uses an unsupported isolation attribute")
        }
        if attributes.contains("@MainActor") {
            let isKnownCompilerAdaptation = compilerAdaptedMainActorClosureOwners.contains { usr in
                info.usr == usr || info.declaration?.contains("usr=\\\"\(usr)\\\"") == true ||
                    info.declaration?.contains("usr=\"\(usr)\"") == true
            }
            guard isMainActorIsolated(info) || isKnownCompilerAdaptation else {
                throw incomplete(candidate, reason: "closure parameter's MainActor type is not bound to the standard MainActor declaration")
            }
            return .mainActor
        }
        if attributes.contains("@Sendable") {
            return .nonisolated
        }
        return .inherit
    }

    private static func explicitClosureAttributeIsolation(
        _ info: SourceKitClient.CursorInfo,
        candidate: Candidate
    ) throws -> ClosureIsolationEffect {
        guard let declaration = info.declaration else {
            throw incomplete(candidate, reason: "explicit closure attribute has no resolved declaration")
        }
        if info.usr == mainActorUSR || isMainActorIsolated(info) {
            return .mainActor
        }
        if declaration.contains("@globalActor") {
            return .nonisolated
        }
        if info.usr == "s:s8SendableP" {
            return .nonisolated
        }
        throw incomplete(candidate, reason: "explicit closure attribute is not a resolved global actor or Sendable")
    }

    private static func finalFunctionParameterTypes(in typeName: String) -> [String]? {
        let characters = Array(typeName)
        let arrows = topLevelArrowOffsets(in: characters)
        guard let finalArrow = arrows.last else { return nil }
        let segmentStart = arrows.dropLast().last.map { $0 + 2 } ?? 0
        let segment = Array(characters[segmentStart ..< finalArrow])
        guard let open = segment.firstIndex(of: "(") else { return nil }
        var depth = 0
        var close: Int?
        for index in open ..< segment.count {
            if segment[index] == "(" { depth += 1 }
            if segment[index] == ")" {
                depth -= 1
                if depth == 0 {
                    close = index
                    break
                }
            }
        }
        guard let close else { return nil }
        return splitTopLevel(Array(segment[(open + 1) ..< close]), separator: ",")
    }

    private static func topLevelArrowOffsets(in characters: [Character]) -> [Int] {
        var offsets: [Int] = []
        var depths = [Character: Int]()
        for index in characters.indices where index + 1 < characters.count {
            updateDepths(
                character: characters[index],
                previous: index > 0 ? characters[index - 1] : nil,
                depths: &depths
            )
            if characters[index] == "-", characters[index + 1] == ">",
               depths.values.allSatisfy({ $0 == 0 })
            {
                offsets.append(index)
            }
        }
        return offsets
    }

    private static func containsTopLevelArrow(_ type: String) -> Bool {
        !topLevelArrowOffsets(in: Array(type)).isEmpty
    }

    private static func splitTopLevel(_ characters: [Character], separator: Character) -> [String] {
        var result: [String] = []
        var start = 0
        var depths = [Character: Int]()
        for index in characters.indices {
            if characters[index] == separator, depths.values.allSatisfy({ $0 == 0 }) {
                result.append(String(characters[start ..< index]).trimmingCharacters(in: .whitespaces))
                start = index + 1
            } else {
                updateDepths(
                    character: characters[index],
                    previous: index > 0 ? characters[index - 1] : nil,
                    depths: &depths
                )
            }
        }
        result.append(
            start < characters.count
                ? String(characters[start...]).trimmingCharacters(in: .whitespaces)
                : ""
        )
        return result
    }

    private static func updateDepths(
        character: Character,
        previous: Character?,
        depths: inout [Character: Int]
    ) {
        let pairs: [Character: Character] = ["(": ")", "[": "]", "<": ">"]
        if let close = pairs[character] {
            depths[close, default: 0] += 1
        } else if pairs.values.contains(character), !(character == ">" && previous == "-") {
            depths[character, default: 0] -= 1
        }
    }

    private static func typeAttributes(in type: String) -> Set<String> {
        let characters = Array(type)
        var attributes = Set<String>()
        var index = 0
        while index < characters.count {
            guard characters[index] == "@" else {
                index += 1
                continue
            }
            var end = index + 1
            while end < characters.count,
                  characters[end].isLetter || characters[end].isNumber || characters[end] == "_"
            {
                end += 1
            }
            attributes.insert(String(characters[index ..< end]))
            index = end
        }
        return attributes
    }

    private static func isKnownBlockingAPI(
        _ info: SourceKitClient.CursorInfo,
        family: BlockingCallInfo.Family
    ) -> Bool {
        guard let name = info.name,
              let usr = info.usr, !usr.isEmpty,
              let module = info.moduleName
        else {
            return false
        }
        switch family {
        case .threadSleep:
            return isThreadSleep(name: name, usr: usr, module: module)
        case .posixSleep:
            return isPOSIXSleep(name: name, usr: usr, module: module)
        case .dataContents:
            return isDataContents(
                name: name, usr: usr, module: module, declaration: info.declaration
            )
        case .stringContents:
            return isStringContents(name: name, module: module, declaration: info.declaration)
        case .fileManager:
            return isFileManagerOperation(usr: usr, module: module)
        case .semaphoreWait:
            return isDispatchWait(
                name: name, usr: usr, module: module,
                declaration: info.declaration, typeName: "DispatchSemaphore"
            )
        case .dispatchGroupWait:
            return isDispatchWait(
                name: name, usr: usr, module: module,
                declaration: info.declaration, typeName: "DispatchGroup"
            )
        case .processWait:
            return isProcessWait(name: name, usr: usr, module: module)
        case .synchronousURLSession:
            return false
        }
    }

    private static func isThreadSleep(name: String, usr: String, module: String) -> Bool {
        name == "sleep(forTimeInterval:)" &&
            usr == "c:objc(cs)NSThread(cm)sleepForTimeInterval:" &&
            module == "Foundation.NSThread"
    }

    private static func isPOSIXSleep(name: String, usr: String, module: String) -> Bool {
        let rootModule = module.split(separator: ".").first.map(String.init) ?? module
        return ["sleep", "usleep", "nanosleep"].contains(name) &&
            usr.hasPrefix("c:@F@") && ["Darwin", "Glibc", "Musl"].contains(rootModule)
    }

    private static func isDataContents(
        name: String,
        usr: String,
        module: String,
        declaration: String?
    ) -> Bool {
        name.hasPrefix("init(contentsOf:") && module.hasPrefix("Foundation") &&
            (usr.contains("DataV") || declaration?.contains("Data") == true)
    }

    private static func isStringContents(
        name: String,
        module: String,
        declaration: String?
    ) -> Bool {
        let isContentsInitializer = name.hasPrefix("init(contentsOf:") ||
            name.hasPrefix("init(contentsOfFile:")
        return isContentsInitializer && module.hasPrefix("Foundation") &&
            declaration?.contains("String") == true
    }

    private static func isFileManagerOperation(usr: String, module: String) -> Bool {
        module == "Foundation.NSFileManager" && usr.contains("NSFileManager")
    }

    private static func isDispatchWait(
        name: String,
        usr: String,
        module: String,
        declaration: String?,
        typeName: String
    ) -> Bool {
        name.hasPrefix("wait(") && module.hasPrefix("Dispatch") &&
            (usr.contains(typeName) || declaration?.contains(typeName) == true)
    }

    private static func isProcessWait(name: String, usr: String, module: String) -> Bool {
        name == "waitUntilExit()" && usr == "c:objc(cs)NSTask" &&
            module == "Foundation.NSTask"
    }

    private static func incomplete(
        _ candidate: Candidate,
        reason: String
    ) -> CompilerResolvedCallExportError {
        .incomplete(
            path: candidate.relativePath,
            line: candidate.findingLocation.line,
            column: candidate.findingLocation.column,
            reason: reason
        )
    }

    private static func candidateOrdering(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.relativePath != rhs.relativePath { return lhs.relativePath < rhs.relativePath }
        if lhs.findingLocation.line != rhs.findingLocation.line {
            return lhs.findingLocation.line < rhs.findingLocation.line
        }
        return lhs.findingLocation.column < rhs.findingLocation.column
    }

    private static func callOrdering(_ lhs: CompilerResolvedCall, _ rhs: CompilerResolvedCall) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        if lhs.column != rhs.column { return lhs.column < rhs.column }
        return lhs.declarationUSR < rhs.declarationUSR
    }
}

private final class ResolvedCallCandidateCollector: SyntaxAnyVisitor {
    let source: SourceFile
    let relativePath: String
    private(set) var candidates: [CompilerResolvedCallExporter.Candidate] = []
    private(set) var failure: CompilerResolvedCallExportError?

    init(source: SourceFile, relativePath: String) {
        self.source = source
        self.relativePath = relativePath
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard failure == nil, let info = BlockingCallClassifier.identify(node) else {
            return failure == nil ? .visitChildren : .skipChildren
        }
        let finding = source.location(of: node)
        guard let callee = calleeToken(node.calledExpression) else {
            failure = exportFailure(finding, "blocking-call callee has no queryable token")
            return .skipChildren
        }
        switch isolationContexts(for: node) {
        case let .resolved(contexts):
            let call = source.location(of: callee)
            candidates.append(
                CompilerResolvedCallExporter.Candidate(
                    source: source,
                    relativePath: relativePath,
                    callLocation: .init(file: source.url.path, line: call.line, column: call.column),
                    isolationContexts: contexts,
                    findingLocation: finding,
                    info: info,
                    matchedConstruct: node.trimmedDescription
                )
            )
        case let .unsupported(reason):
            failure = exportFailure(finding, reason)
        case .missing:
            failure = exportFailure(finding, "blocking call has no named enclosing declaration")
        }
        return .visitChildren
    }

    private enum EnclosingContext {
        case resolved([CompilerResolvedCallExporter.IsolationContext])
        case unsupported(String)
        case missing
    }

    private enum ClosureContextResult {
        case resolved(CompilerResolvedCallExporter.IsolationContext)
        case unsupported(String)
    }

    private func isolationContexts(for node: FunctionCallExprSyntax) -> EnclosingContext {
        var propertyToken: TokenSyntax?
        var closures: [ClosureExprSyntax] = []
        var ancestor = Syntax(node).parent
        while let current = ancestor {
            if let closure = current.as(ClosureExprSyntax.self) {
                closures.append(closure)
            }
            if current.is(FunctionParameterSyntax.self) {
                return .unsupported("blocking call is inside a default argument")
            }
            if let declaration = current.as(FunctionDeclSyntax.self) {
                return resolvedContexts(declaration.name, closures: closures)
            }
            if let declaration = current.as(InitializerDeclSyntax.self) {
                return resolvedContexts(declaration.initKeyword, closures: closures)
            }
            if let declaration = current.as(DeinitializerDeclSyntax.self) {
                return resolvedContexts(declaration.deinitKeyword, closures: closures)
            }
            if let declaration = current.as(SubscriptDeclSyntax.self) {
                return resolvedContexts(declaration.subscriptKeyword, closures: closures)
            }
            if propertyToken == nil, let declaration = current.as(VariableDeclSyntax.self) {
                propertyToken = declaration.bindings.first?.pattern
                    .as(IdentifierPatternSyntax.self)?.identifier
            }
            ancestor = current.parent
        }
        guard let propertyToken else { return .missing }
        return resolvedContexts(propertyToken, closures: closures)
    }

    private func resolvedContexts(
        _ declaration: TokenSyntax,
        closures: [ClosureExprSyntax]
    ) -> EnclosingContext {
        var contexts = [isolationContext(kind: .declaration, token: declaration)]
        for closure in closures.reversed() {
            switch closureIsolationContext(closure) {
            case let .resolved(context):
                contexts.append(context)
            case let .unsupported(reason):
                return .unsupported(reason)
            }
        }
        return .resolved(contexts)
    }

    private func closureIsolationContext(
        _ closure: ClosureExprSyntax
    ) -> ClosureContextResult {
        let attributes = closure.signature?.attributes.compactMap { element -> AttributeSyntax? in
            guard case let .attribute(attribute) = element else { return nil }
            return attribute
        } ?? []
        if attributes.count == 1, let token = attributes[0].attributeName.firstToken(viewMode: .sourceAccurate) {
            return .resolved(isolationContext(kind: .explicitAttribute, token: token))
        }
        if !attributes.isEmpty {
            return .unsupported("closure has multiple explicit isolation attributes")
        }
        guard let call = directEnclosingCall(for: closure),
              let token = calleeToken(call.calledExpression)
        else {
            return .unsupported("closure has no directly queryable callable isolation context")
        }
        return .resolved(isolationContext(kind: .closureParameter, token: token))
    }

    private func directEnclosingCall(for closure: ClosureExprSyntax) -> FunctionCallExprSyntax? {
        var ancestor = Syntax(closure).parent
        while let current = ancestor {
            if let call = current.as(FunctionCallExprSyntax.self), isDirectArgument(closure, of: call) {
                return call
            }
            if current.is(ClosureExprSyntax.self) { return nil }
            ancestor = current.parent
        }
        return nil
    }

    private func isDirectArgument(
        _ closure: ClosureExprSyntax,
        of call: FunctionCallExprSyntax
    ) -> Bool {
        call.arguments.contains { $0.expression.id == closure.id } ||
            call.trailingClosure?.id == closure.id ||
            call.additionalTrailingClosures.contains { $0.closure.id == closure.id }
    }

    private func isolationContext(
        kind: CompilerResolvedCallExporter.IsolationContext.Kind,
        token: TokenSyntax
    ) -> CompilerResolvedCallExporter.IsolationContext {
        let location = source.location(of: token)
        return .init(
            kind: kind,
            location: .init(file: source.url.path, line: location.line, column: location.column)
        )
    }

    private func calleeToken(_ expression: ExprSyntax) -> TokenSyntax? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return calleeToken(call.calledExpression)
        }
        return nil
    }

    private func exportFailure(_ location: Location, _ reason: String) -> CompilerResolvedCallExportError {
        .incomplete(
            path: relativePath,
            line: location.line,
            column: location.column,
            reason: reason
        )
    }
}
