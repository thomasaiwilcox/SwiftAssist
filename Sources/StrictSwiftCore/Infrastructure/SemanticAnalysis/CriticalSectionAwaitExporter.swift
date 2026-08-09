import Foundation
import SwiftSyntax

/// Builds compiler-proven `critical-section-await` facts from SourceKit-resolved
/// lock APIs. Ambiguous control flow is rejected instead of approximated.
enum CriticalSectionAwaitExporter {
    struct ScopeID: Hashable, Sendable {
        let path: String
        let startOffset: Int
        let endOffset: Int
        let description: String
    }

    struct BlockID: Hashable, Sendable {
        let startOffset: Int
        let endOffset: Int
    }

    enum Placement: Sendable {
        case direct
        case deferredRelease
        case unsupported(String)
    }

    struct LockCandidate: Sendable {
        let source: SourceFile
        let relativePath: String
        let apiLocation: SourceKitClient.Location
        let instanceLocation: SourceKitClient.Location?
        let scope: ScopeID
        let block: BlockID?
        let position: Int
        let placement: Placement
        let spelling: String
        let conditionallyCompiled: Bool
    }

    struct AwaitCandidate: Sendable {
        let source: SourceFile
        let relativePath: String
        let declarationLocation: SourceKitClient.Location?
        let scope: ScopeID
        let block: BlockID?
        let position: Int
        let findingLocation: Location
        let matchedConstruct: String
        let conditionallyCompiled: Bool
    }

    struct Model: Sendable {
        let lockCandidates: [LockCandidate]
        let awaitCandidates: [AwaitCandidate]

        static let empty = Model(lockCandidates: [], awaitCandidates: [])

        var conditionalSourcePaths: Set<String> {
            Set(
                lockCandidates.filter(\.conditionallyCompiled).map { $0.source.url.path } +
                    awaitCandidates.filter(\.conditionallyCompiled).map { $0.source.url.path }
            )
        }

        func primaryQueryLocations(
            activeReferenceLocations: Set<SourceKitClient.Location>
        ) -> [SourceKitClient.Location] {
            Array(Set(activeLockCandidates(activeReferenceLocations).map(\.apiLocation)))
        }

        func secondaryQueryLocations(
            primaryResolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo],
            activeReferenceLocations: Set<SourceKitClient.Location>
        ) throws -> [SourceKitClient.Location] {
            let activeLocks = activeLockCandidates(activeReferenceLocations)
            let activeAwaits = activeAwaitCandidates(activeReferenceLocations)
            let knownScopes = try scopesWithKnownLockAPIs(
                primaryResolutions,
                lockCandidates: activeLocks,
                awaitCandidates: activeAwaits
            )
            guard !knownScopes.isEmpty else { return [] }
            var locations: Set<SourceKitClient.Location> = []
            for candidate in activeLocks where knownScopes.contains(candidate.scope) {
                guard let instanceLocation = candidate.instanceLocation else {
                    throw incomplete(candidate, reason: "lock instance has no queryable declaration token")
                }
                locations.insert(instanceLocation)
            }
            for candidate in activeAwaits where knownScopes.contains(candidate.scope) {
                guard let declarationLocation = candidate.declarationLocation else {
                    throw incomplete(candidate, reason: "awaited expression has no queryable declaration token")
                }
                locations.insert(declarationLocation)
            }
            return Array(locations)
        }

        func resolvedCalls(
            resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo],
            activeReferenceLocations: Set<SourceKitClient.Location> = []
        ) throws -> [CompilerResolvedCall] {
            let activeLocks = activeLockCandidates(activeReferenceLocations)
            let activeAwaits = activeAwaitCandidates(activeReferenceLocations)
            let known = try resolvedLockCandidates(activeLocks, resolutions: resolutions)
            let awaitsByScope = Dictionary(grouping: activeAwaits, by: \.scope)
            let locksByScope = Dictionary(grouping: known, by: { $0.candidate.scope })
            var calls: [CompilerResolvedCall] = []
            for scope in locksByScope.keys.sorted(by: scopeOrdering) {
                guard let awaits = awaitsByScope[scope], !awaits.isEmpty else { continue }
                calls.append(contentsOf: try resolveScope(
                    scope,
                    locks: locksByScope[scope] ?? [],
                    awaits: awaits,
                    resolutions: resolutions
                ))
            }
            return calls.sorted(by: callOrdering)
        }

        func knownLockCandidateCount(
            resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo],
            activeReferenceLocations: Set<SourceKitClient.Location> = []
        ) throws -> Int {
            try resolvedLockCandidates(
                activeLockCandidates(activeReferenceLocations),
                resolutions: resolutions
            ).count
        }

        private func scopesWithKnownLockAPIs(
            _ resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo],
            lockCandidates: [LockCandidate],
            awaitCandidates: [AwaitCandidate]
        ) throws -> Set<ScopeID> {
            let awaitsByScope = Set(awaitCandidates.map(\.scope))
            var result: Set<ScopeID> = []
            for candidate in lockCandidates {
                guard let info = resolutions[candidate.apiLocation] else {
                    throw incomplete(candidate, reason: "SourceKit did not resolve an active potential lock API")
                }
                if classify(info, spelling: candidate.spelling) != nil,
                   awaitsByScope.contains(candidate.scope) {
                    result.insert(candidate.scope)
                }
            }
            return result
        }

        private func resolvedLockCandidates(
            _ lockCandidates: [LockCandidate],
            resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo]
        ) throws -> [ResolvedLockCandidate] {
            var result: [ResolvedLockCandidate] = []
            for candidate in lockCandidates {
                guard let info = resolutions[candidate.apiLocation] else {
                    throw incomplete(candidate, reason: "SourceKit did not resolve an active potential lock API")
                }
                guard let api = classify(info, spelling: candidate.spelling) else { continue }
                result.append(ResolvedLockCandidate(candidate: candidate, api: api, apiInfo: info))
            }
            return result
        }

        private func activeLockCandidates(
            _ activeReferenceLocations: Set<SourceKitClient.Location>
        ) -> [LockCandidate] {
            lockCandidates.filter {
                !$0.conditionallyCompiled || activeReferenceLocations.contains($0.apiLocation)
            }
        }

        private func activeAwaitCandidates(
            _ activeReferenceLocations: Set<SourceKitClient.Location>
        ) -> [AwaitCandidate] {
            awaitCandidates.filter { candidate in
                guard candidate.conditionallyCompiled else { return true }
                guard let location = candidate.declarationLocation else { return true }
                return activeReferenceLocations.contains(location)
            }
        }

        private func resolveScope(
            _ scope: ScopeID,
            locks: [ResolvedLockCandidate],
            awaits: [AwaitCandidate],
            resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo]
        ) throws -> [CompilerResolvedCall] {
            let blockIDs = Set(locks.compactMap(\.candidate.block) + awaits.compactMap(\.block))
            guard blockIDs.count == 1,
                  locks.allSatisfy({ $0.candidate.block != nil }),
                  awaits.allSatisfy({ $0.block != nil }) else {
                throw incomplete(
                    scope,
                    candidate: awaits[0],
                    reason: "lock and await control flow is not one provably linear code block"
                )
            }

            let resolvedLocks = try locks.map { lock -> LockEvent in
                if case .unsupported(let reason) = lock.candidate.placement {
                    throw incomplete(lock.candidate, reason: reason)
                }
                if case .deferredRelease = lock.candidate.placement,
                   lock.api.action == .acquire {
                    throw incomplete(lock.candidate, reason: "lock acquisition inside defer is unsupported")
                }
                guard let instanceLocation = lock.candidate.instanceLocation,
                      let instance = resolutions[instanceLocation],
                      let instanceUSR = instance.usr,
                      !instanceUSR.isEmpty else {
                    throw incomplete(lock.candidate, reason: "SourceKit did not resolve the lock instance")
                }
                return LockEvent(lock: lock, instanceUSR: instanceUSR)
            }

            let events = scopeEvents(locks: resolvedLocks, awaits: awaits)
            var active: [String: [LockEvent]] = [:]
            var findings: [CompilerResolvedCall] = []
            for event in events {
                switch event {
                case .lock(let lock):
                    switch lock.lock.api.action {
                    case .acquire:
                        active[lock.instanceUSR, default: []].append(lock)
                    case .release:
                        if case .direct = lock.lock.candidate.placement {
                            _ = active[lock.instanceUSR]?.popLast()
                            if active[lock.instanceUSR]?.isEmpty == true {
                                active.removeValue(forKey: lock.instanceUSR)
                            }
                        }
                    }
                case .await(let candidate):
                    for lock in active.values.compactMap(\.last).sorted(by: lockEventOrdering) {
                        findings.append(try finding(
                            for: candidate,
                            lock: lock,
                            scope: scope,
                            resolutions: resolutions
                        ))
                    }
                }
            }
            return findings
        }

        private func finding(
            for candidate: AwaitCandidate,
            lock: LockEvent,
            scope: ScopeID,
            resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo]
        ) throws -> CompilerResolvedCall {
            guard let declarationLocation = candidate.declarationLocation,
                  let awaited = resolutions[declarationLocation],
                  let awaitedUSR = awaited.usr,
                  !awaitedUSR.isEmpty else {
                throw incomplete(candidate, reason: "SourceKit did not resolve the awaited declaration")
            }
            let apiInfo = lock.lock.apiInfo
            guard let lockDeclarationUSR = apiInfo.usr, !lockDeclarationUSR.isEmpty else {
                throw incomplete(lock.lock.candidate, reason: "resolved lock API has no declaration USR")
            }
            return CompilerResolvedCall(
                ruleId: "critical-section-await",
                declarationUSR: awaitedUSR,
                message: "Suspension while a \(lock.lock.api.family) critical section is held",
                file: candidate.relativePath,
                line: candidate.findingLocation.line,
                column: candidate.findingLocation.column,
                matchedConstruct: candidate.matchedConstruct,
                supportingContext: [
                    "awaitDeclaration": awaited.declaration ?? "",
                    "knownCriticalSectionAPI": "true",
                    "lockAPIFamily": lock.lock.api.family,
                    "lockDeclarationUSR": lockDeclarationUSR,
                    "lockInstanceUSR": lock.instanceUSR,
                    "lockScope": scope.description,
                    "sourceKitLockDeclaration": apiInfo.declaration ?? "",
                    "sourceKitLockModule": apiInfo.moduleName ?? "",
                ]
            )
        }
    }

    static func collect(
        _ sourceFiles: [SourceFile],
        projectRoot: URL
    ) throws -> Model {
        var locks: [LockCandidate] = []
        var awaits: [AwaitCandidate] = []
        for source in sourceFiles {
            let relativePath = try relativePath(of: source.url, projectRoot: projectRoot)
            let collector = CriticalSectionCandidateCollector(
                source: source,
                relativePath: relativePath
            )
            collector.walk(source.tree)
            locks.append(contentsOf: collector.lockCandidates)
            awaits.append(contentsOf: collector.awaitCandidates)
        }
        return Model(
            lockCandidates: locks.sorted(by: lockCandidateOrdering),
            awaitCandidates: awaits.sorted(by: awaitCandidateOrdering)
        )
    }

    private enum Action: Sendable {
        case acquire
        case release
    }

    private struct LockAPI: Sendable {
        let action: Action
        let family: String
    }

    private struct ResolvedLockCandidate: Sendable {
        let candidate: LockCandidate
        let api: LockAPI
        let apiInfo: SourceKitClient.CursorInfo
    }

    private struct LockEvent: Sendable {
        let lock: ResolvedLockCandidate
        let instanceUSR: String
    }

    private enum ScopeEvent: Sendable {
        case lock(LockEvent)
        case await(AwaitCandidate)

        var position: Int {
            switch self {
            case .lock(let event): return event.lock.candidate.position
            case .await(let event): return event.position
            }
        }
    }

    private static func classify(
        _ info: SourceKitClient.CursorInfo,
        spelling: String
    ) -> LockAPI? {
        guard !info.isInternal,
              info.usr?.isEmpty == false,
              let module = info.moduleName else {
            return nil
        }
        let declarationIdentity = [module, info.declaration ?? ""].joined(separator: " ")
        let foundationTypes = ["NSLock", "NSRecursiveLock", "NSCondition", "NSConditionLock"]
        if module.hasPrefix("Foundation"),
           foundationTypes.contains(where: declarationIdentity.contains) {
            if ["lock", "lock(whenCondition:)"].contains(spelling) {
                return LockAPI(action: .acquire, family: "Foundation lock")
            }
            if ["unlock", "unlock(withCondition:)"].contains(spelling) {
                return LockAPI(action: .release, family: "Foundation lock")
            }
        }
        if module.hasPrefix("Dispatch"), declarationIdentity.contains("DispatchSemaphore") {
            if spelling == "wait" && info.name == "wait()" {
                return LockAPI(action: .acquire, family: "Dispatch semaphore")
            }
            if spelling == "signal" && info.name == "signal()" {
                return LockAPI(action: .release, family: "Dispatch semaphore")
            }
        }
        if spelling == "os_unfair_lock_lock", info.usr == "c:@F@os_unfair_lock_lock" {
            return LockAPI(action: .acquire, family: "os_unfair_lock")
        }
        if spelling == "os_unfair_lock_unlock", info.usr == "c:@F@os_unfair_lock_unlock" {
            return LockAPI(action: .release, family: "os_unfair_lock")
        }
        return nil
    }

    private static func scopeEvents(
        locks: [LockEvent],
        awaits: [AwaitCandidate]
    ) -> [ScopeEvent] {
        (locks.map(ScopeEvent.lock) + awaits.map(ScopeEvent.await)).sorted {
            if $0.position != $1.position { return $0.position < $1.position }
            switch ($0, $1) {
            case (.lock, .await): return true
            case (.await, .lock): return false
            default: return false
            }
        }
    }

    private static func incomplete(
        _ candidate: LockCandidate,
        reason: String
    ) -> CompilerResolvedCallExportError {
        let location = candidate.source.location(for: .init(utf8Offset: candidate.position))
        return .incomplete(
            path: candidate.relativePath,
            line: location.line,
            column: location.column,
            reason: reason
        )
    }

    private static func incomplete(
        _ candidate: AwaitCandidate,
        reason: String
    ) -> CompilerResolvedCallExportError {
        .incomplete(
            path: candidate.relativePath,
            line: candidate.findingLocation.line,
            column: candidate.findingLocation.column,
            reason: reason
        )
    }

    private static func incomplete(
        _ scope: ScopeID,
        candidate: AwaitCandidate,
        reason: String
    ) -> CompilerResolvedCallExportError {
        .incomplete(
            path: scope.path,
            line: candidate.findingLocation.line,
            column: candidate.findingLocation.column,
            reason: reason
        )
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

    private static func scopeOrdering(_ lhs: ScopeID, _ rhs: ScopeID) -> Bool {
        if lhs.path != rhs.path { return lhs.path < rhs.path }
        return lhs.startOffset < rhs.startOffset
    }

    private static func lockCandidateOrdering(_ lhs: LockCandidate, _ rhs: LockCandidate) -> Bool {
        if lhs.relativePath != rhs.relativePath { return lhs.relativePath < rhs.relativePath }
        return lhs.position < rhs.position
    }

    private static func awaitCandidateOrdering(_ lhs: AwaitCandidate, _ rhs: AwaitCandidate) -> Bool {
        if lhs.relativePath != rhs.relativePath { return lhs.relativePath < rhs.relativePath }
        return lhs.position < rhs.position
    }

    private static func lockEventOrdering(_ lhs: LockEvent, _ rhs: LockEvent) -> Bool {
        if lhs.lock.candidate.relativePath != rhs.lock.candidate.relativePath {
            return lhs.lock.candidate.relativePath < rhs.lock.candidate.relativePath
        }
        if lhs.lock.candidate.position != rhs.lock.candidate.position {
            return lhs.lock.candidate.position < rhs.lock.candidate.position
        }
        return lhs.instanceUSR < rhs.instanceUSR
    }

    private static func callOrdering(_ lhs: CompilerResolvedCall, _ rhs: CompilerResolvedCall) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        if lhs.column != rhs.column { return lhs.column < rhs.column }
        return lhs.supportingContext["lockInstanceUSR", default: ""] <
            rhs.supportingContext["lockInstanceUSR", default: ""]
    }
}

private final class CriticalSectionCandidateCollector: SyntaxAnyVisitor {
    private static let candidateNames: Set<String> = [
        "lock", "lock(whenCondition:)", "signal", "unlock", "unlock(withCondition:)", "wait",
    ]
    private static let freeFunctionCandidateNames: Set<String> = [
        "os_unfair_lock_lock", "os_unfair_lock_unlock",
    ]

    let source: SourceFile
    let relativePath: String
    private(set) var lockCandidates: [CriticalSectionAwaitExporter.LockCandidate] = []
    private(set) var awaitCandidates: [CriticalSectionAwaitExporter.AwaitCandidate] = []

    init(source: SourceFile, relativePath: String) {
        self.source = source
        self.relativePath = relativePath
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            let spelling = member.declName.trimmedDescription
            guard Self.candidateNames.contains(spelling) else { return .visitChildren }
            appendLockCandidate(
                node,
                apiToken: member.declName.baseName,
                instanceToken: member.base.flatMap(referenceToken),
                spelling: spelling
            )
        } else if let reference = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            let spelling = reference.baseName.text
            guard Self.freeFunctionCandidateNames.contains(spelling) else {
                return .visitChildren
            }
            appendLockCandidate(
                node,
                apiToken: reference.baseName,
                instanceToken: node.arguments.first.flatMap { referenceToken($0.expression) },
                spelling: spelling
            )
        }
        return .visitChildren
    }

    private func appendLockCandidate(
        _ node: FunctionCallExprSyntax,
        apiToken: TokenSyntax,
        instanceToken: TokenSyntax?,
        spelling: String
    ) {
        guard let scope = scopeID(for: Syntax(node)) else { return }
        let api = source.location(of: apiToken)
        let instance = instanceToken.map(source.location(of:))
        let structure = placement(for: node)
        lockCandidates.append(
            .init(
                source: source,
                relativePath: relativePath,
                apiLocation: queryLocation(api),
                instanceLocation: instance.map(queryLocation),
                scope: scope,
                block: structure.block,
                position: node.positionAfterSkippingLeadingTrivia.utf8Offset,
                placement: structure.placement,
                spelling: spelling,
                conditionallyCompiled: isConditionallyCompiled(Syntax(node))
            )
        )
    }

    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
        guard let scope = scopeID(for: Syntax(node)) else { return .visitChildren }
        let declaration = awaitedDeclarationToken(node.expression).map(source.location(of:))
        awaitCandidates.append(
            .init(
                source: source,
                relativePath: relativePath,
                declarationLocation: declaration.map(queryLocation),
                scope: scope,
                block: blockID(for: Syntax(node)),
                position: node.positionAfterSkippingLeadingTrivia.utf8Offset,
                findingLocation: source.location(of: node),
                matchedConstruct: node.trimmedDescription,
                conditionallyCompiled: isConditionallyCompiled(Syntax(node))
            )
        )
        return .visitChildren
    }

    private func placement(
        for node: FunctionCallExprSyntax
    ) -> (block: CriticalSectionAwaitExporter.BlockID?, placement: CriticalSectionAwaitExporter.Placement) {
        var enclosing = Syntax(node).parent
        while let value = enclosing {
            if let deferred = value.as(DeferStmtSyntax.self) {
                let block = blockID(above: Syntax(deferred))
                guard deferred.body.statements.count == 1 else {
                    return (block, .unsupported("defer containing a lock operation must contain exactly one statement"))
                }
                return (block, .deferredRelease)
            }
            if isScopeBoundary(value) {
                break
            }
            enclosing = value.parent
        }

        var current = Syntax(node)
        var unsupportedControlFlow = false
        while let parent = current.parent {
            if isControlFlow(parent) {
                unsupportedControlFlow = true
            }
            if parent.is(CodeBlockItemSyntax.self) {
                let block = blockID(above: parent)
                return unsupportedControlFlow
                    ? (block, .unsupported("lock operation is nested in control-flow syntax"))
                    : (block, .direct)
            }
            current = parent
        }
        return (nil, .unsupported("lock operation is not contained by a code block item"))
    }

    private func isScopeBoundary(_ syntax: Syntax) -> Bool {
        syntax.is(ClosureExprSyntax.self) || syntax.is(FunctionDeclSyntax.self) ||
            syntax.is(InitializerDeclSyntax.self) || syntax.is(DeinitializerDeclSyntax.self) ||
            syntax.is(SubscriptDeclSyntax.self) || syntax.is(AccessorDeclSyntax.self)
    }

    private func isControlFlow(_ syntax: Syntax) -> Bool {
        syntax.is(IfExprSyntax.self) || syntax.is(GuardStmtSyntax.self) ||
            syntax.is(WhileStmtSyntax.self) || syntax.is(RepeatStmtSyntax.self) ||
            syntax.is(ForStmtSyntax.self) || syntax.is(SwitchExprSyntax.self)
    }

    private func scopeID(for syntax: Syntax) -> CriticalSectionAwaitExporter.ScopeID? {
        var current: Syntax? = syntax
        while let value = current {
            if value.is(ClosureExprSyntax.self) || value.is(FunctionDeclSyntax.self) ||
                value.is(InitializerDeclSyntax.self) || value.is(DeinitializerDeclSyntax.self) ||
                value.is(SubscriptDeclSyntax.self) || value.is(AccessorDeclSyntax.self) {
                return scopeID(value)
            }
            current = value.parent
        }
        return scopeID(Syntax(source.tree))
    }

    private func scopeID(_ syntax: Syntax) -> CriticalSectionAwaitExporter.ScopeID {
        let start = source.location(for: syntax.positionAfterSkippingLeadingTrivia)
        let end = source.location(for: syntax.endPositionBeforeTrailingTrivia)
        return .init(
            path: relativePath,
            startOffset: syntax.positionAfterSkippingLeadingTrivia.utf8Offset,
            endOffset: syntax.endPositionBeforeTrailingTrivia.utf8Offset,
            description: "\(relativePath):\(start.line):\(start.column)-\(end.line):\(end.column)"
        )
    }

    private func blockID(for syntax: Syntax) -> CriticalSectionAwaitExporter.BlockID? {
        blockID(above: syntax)
    }

    private func blockID(above syntax: Syntax) -> CriticalSectionAwaitExporter.BlockID? {
        var current: Syntax? = syntax
        while let value = current {
            if let block = value.as(CodeBlockSyntax.self) {
                return .init(
                    startOffset: block.positionAfterSkippingLeadingTrivia.utf8Offset,
                    endOffset: block.endPositionBeforeTrailingTrivia.utf8Offset
                )
            }
            current = value.parent
        }
        return nil
    }

    private func referenceToken(_ expression: ExprSyntax) -> TokenSyntax? {
        if let inOut = expression.as(InOutExprSyntax.self) {
            return referenceToken(inOut.expression)
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName
        }
        return nil
    }

    private func isConditionallyCompiled(_ syntax: Syntax) -> Bool {
        var current = syntax.parent
        while let value = current {
            if value.is(IfConfigClauseSyntax.self) { return true }
            current = value.parent
        }
        return false
    }

    private func awaitedDeclarationToken(_ expression: ExprSyntax) -> TokenSyntax? {
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return referenceToken(call.calledExpression)
        }
        return referenceToken(expression)
    }

    private func queryLocation(_ location: Location) -> SourceKitClient.Location {
        .init(file: source.url.path, line: location.line, column: location.column)
    }
}
