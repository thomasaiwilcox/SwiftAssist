import Foundation
import SwiftSyntax

/// Project-scoped repeated-code analysis. Candidate generation is fingerprint
/// based so fuzzy matching does not devolve into an all-pairs comparison.
final class DuplicationAnalyzer: Sendable {
    struct Settings: Sendable {
        let minimumTokens: Int
        let minimumStatements: Int
        let minimumStructuralSimilarity: Double
        let minimumBehavioralSimilarity: Double
        let compareAcrossModules: Bool
        let analyzeTests: Bool
        let analyzeFuzzyTestMatches: Bool
        let excludeGenerated: Bool
        let maxCandidatesPerRegion: Int

        init(_ configuration: RuleSpecificConfiguration) {
            minimumTokens = configuration.parameter("minimumTokens", defaultValue: 50)
            minimumStatements = configuration.parameter("minimumStatements", defaultValue: 6)
            minimumStructuralSimilarity = configuration.parameter(
                "minimumStructuralSimilarity",
                defaultValue: 0.82
            )
            minimumBehavioralSimilarity = configuration.parameter(
                "minimumBehavioralSimilarity",
                defaultValue: 0.80
            )
            compareAcrossModules = configuration.parameter("compareAcrossModules", defaultValue: false)
            analyzeTests = configuration.parameter("analyzeTests", defaultValue: true)
            analyzeFuzzyTestMatches = configuration.parameter(
                "analyzeFuzzyTestMatches",
                defaultValue: false
            )
            excludeGenerated = configuration.parameter("excludeGenerated", defaultValue: true)
            maxCandidatesPerRegion = configuration.parameter("maxCandidatesPerRegion", defaultValue: 64)
        }
    }

    struct CallReference: Hashable, Sendable {
        let name: String
        let location: SemanticTypeResolver.ReferenceLocation
    }

    struct Candidate: Sendable {
        let file: SourceFile
        let range: SourceRange
        let symbol: String
        let module: String
        let role: DuplicationCodeRole
        let isTestEntryPoint: Bool
        let declaredContracts: Set<String>
        let exactTokens: [String]
        let renamedTokens: [String]
        let exactHash: UInt64
        let renamedHash: UInt64
        let structuralHash: UInt64
        let controlFlow: [String]
        let calls: [CallReference]
        let effects: Set<String>
        let literals: [String]
        let syntaxShingles: Set<UInt64>
        let shingles: Set<UInt64>
        let controlFlowShingles: Set<UInt64>
        let signature: [UInt64]
        let callNames: Set<String>

        var tokenCount: Int { exactTokens.count }

        var regionIdentity: String {
            Self.hex(Self.hash("\(portablePath)|\(symbol)|\(range.startLine)|\(structuralHash)"))
        }

        var stableRegionIdentity: String {
            Self.hex(Self.hash("\(portablePath)|\(symbol)|\(structuralHash)|\(tokenCount)"))
        }

        var portablePath: String {
            let components = file.url.standardizedFileURL.pathComponents
            let roots: Set<String> = ["Sources", "Tests", "Plugins", "AppleTargets"]
            if let index = components.lastIndex(where: roots.contains) {
                return components[index...].joined(separator: "/")
            }
            return file.url.lastPathComponent
        }

        static func hash(_ value: String) -> UInt64 {
            var result: UInt64 = 14695981039346656037
            for byte in value.utf8 {
                result ^= UInt64(byte)
                result = result &* 1099511628211
            }
            return result
        }

        /// Hash token sequences without allocating the separator-joined string.
        /// The byte stream matches `tokens.joined(separator: "\u{1f}")`.
        static func hashTokens<S: Sequence>(_ tokens: S) -> UInt64 where S.Element == String {
            var result: UInt64 = 14695981039346656037
            var needsSeparator = false
            for token in tokens {
                if needsSeparator {
                    result ^= 0x1f
                    result = result &* 1099511628211
                }
                for byte in token.utf8 {
                    result ^= UInt64(byte)
                    result = result &* 1099511628211
                }
                needsSeparator = true
            }
            return result
        }

        static func hex(_ value: UInt64) -> String {
            String(format: "%016llx", value)
        }

        static func precedes(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            if lhs.file.url.path != rhs.file.url.path { return lhs.file.url.path < rhs.file.url.path }
            if lhs.range.startLine != rhs.range.startLine { return lhs.range.startLine < rhs.range.startLine }
            if lhs.range.startColumn != rhs.range.startColumn {
                return lhs.range.startColumn < rhs.range.startColumn
            }
            return lhs.range.endLine < rhs.range.endLine
        }
    }

    struct Match: Sendable {
        let indices: [Int]
        let classification: DuplicationClassification
        let syntax: Double
        let structure: Double
        let controlFlow: Double
        let calls: Double
    }

    private let settings: Settings
    private let projectRoot: URL
    private let moduleMappings: [ConfiguredDependencyPolicy.Mapping]

    init(settings: Settings, context: AnalysisContext) {
        self.settings = settings
        self.projectRoot = context.projectRoot
        let moduleSettings = context.configuration.configuration(for: "module-boundary")
        let mappings: [String] = moduleSettings.parameter("sourceModuleMappings", defaultValue: [])
        self.moduleMappings = ConfiguredDependencyPolicy.mappings(from: mappings)
    }

    func analyze(files: [SourceFile], context: AnalysisContext) async -> [Violation] {
        let startedAt = Date()
        let candidates = files
            .filter { file in
                context.configuration.shouldAnalyze(
                    ruleId: "code-duplication",
                    sourceFile: file
                ) &&
                    shouldAnalyze(file)
            }
            .flatMap(collectCandidates)
            .sorted(by: Candidate.precedes)
        StrictSwiftLogger.debug(
            "Code duplication candidate regions: \(candidates.count) in \(elapsed(since: startedAt))s"
        )
        guard candidates.count > 1 else { return [] }

        let matcher = DuplicationMatcher(settings: settings)
        let matches = matcher.coalescedMatches(
            matcher.findMatches(in: candidates),
            candidates: candidates
        )
        let matchedAt = Date()
        StrictSwiftLogger.debug(
            "Code duplication candidate matches: \(matches.count) in \(elapsed(since: startedAt))s"
        )
        var packets: [DuplicationDecisionPacket] = []
        var seenGroups = Set<String>()
        let packetBuilder = DuplicationPacketBuilder(context: context)
        for match in matches {
            let group = match.indices.map { candidates[$0] }.sorted(by: Candidate.precedes)
            let regionKey = group.map(\.regionIdentity).joined(separator: "|")
            guard seenGroups.insert(regionKey).inserted else { continue }
            packets.append(await packetBuilder.makePacket(for: group, match: match))
        }
        StrictSwiftLogger.debug(
            "Code duplication decision packets: \(packets.count) in \(elapsed(since: matchedAt))s"
        )

        // A packet assessed as likely intentional is evidence against emitting
        // an extraction warning. Low-confidence fuzzy resemblance is likewise
        // not strong enough for a formal finding. Exact and identifier-renamed
        // hashes remain verified clone evidence even when differing names lower
        // the aggregate similarity score.
        let actionablePackets = packets.filter {
            let isVerifiedHashClone = $0.classification == .exact || $0.classification == .renamed
            return (isVerifiedHashClone || $0.confidenceBand != .low) &&
                $0.recommendation != .likelyIntentional
        }
        StrictSwiftLogger.debug(
            "Code duplication abstained from \(packets.count - actionablePackets.count) low-confidence fuzzy or likely-intentional packets"
        )

        // Prefer maximal regions and stronger classifications when overlapping
        // windows describe the same repeated source. Verified hash-clone
        // families prefer their widest occurrence set so an exact subset is
        // not emitted again beside the encompassing renamed family.
        let ordered = actionablePackets.sorted { lhs, rhs in
            if evidenceRank(lhs.classification) != evidenceRank(rhs.classification) {
                return evidenceRank(lhs.classification) < evidenceRank(rhs.classification)
            }
            let leftSize = representativeRegionSize(lhs)
            let rightSize = representativeRegionSize(rhs)
            if leftSize != rightSize { return leftSize > rightSize }
            if lhs.regions.count != rhs.regions.count {
                return lhs.regions.count > rhs.regions.count
            }
            if classificationRank(lhs.classification) != classificationRank(rhs.classification) {
                return classificationRank(lhs.classification) < classificationRank(rhs.classification)
            }
            return lhs.groupId < rhs.groupId
        }
        var accepted: [DuplicationDecisionPacket] = []
        for packet in ordered where !isRedundant(packet, withAny: accepted) {
            accepted.append(packet)
        }
        return accepted.sorted { $0.groupId < $1.groupId }.compactMap(makeViolation)
    }

    private func shouldAnalyze(_ file: SourceFile) -> Bool {
        if !settings.analyzeTests && file.isTestSource { return false }
        let source = file.source()
        // Every supported candidate is a brace-delimited executable body.
        // Avoid walking declaration-only generated or synthetic files.
        guard source.contains("{") else { return false }
        guard settings.excludeGenerated else { return true }
        let path = file.url.path.lowercased()
        if path.contains("/generated/") || path.contains(".generated.") ||
            path.hasSuffix(".pb.swift") || path.hasSuffix(".api.swift") {
            return false
        }
        let header = source.prefix(512).lowercased()
        return !header.contains("generated by") &&
            !header.contains("do not edit") &&
            !header.contains("@generated")
    }

    private func collectCandidates(from file: SourceFile) -> [Candidate] {
        let converter = file.cachedLocationConverter
        let collector = CodeRegionCollector(converter: converter)
        collector.walk(file.tree)
        let module = resolvedModule(for: file)
        var result: [Candidate] = []
        var seenRanges = Set<String>()

        for region in collector.regions {
            let statements = region.statements
            guard statements.count >= settings.minimumStatements else { continue }
            let tokenGroups = statements.map { Array($0.tokens(viewMode: .sourceAccurate)) }
            var windows: [Swift.Range<Int>] = [0..<statements.count]
            if statements.count > settings.minimumStatements {
                let length = settings.minimumStatements
                for start in 0...(statements.count - length) {
                    windows.append(start..<(start + length))
                }
            }
            for window in windows {
                guard let candidate = makeCandidate(
                    tokens: tokenGroups[window].flatMap { $0 },
                    first: statements[window.lowerBound],
                    last: statements[window.upperBound - 1],
                    region: region,
                    module: module,
                    file: file
                ), candidate.tokenCount >= settings.minimumTokens else { continue }
                let rangeKey = "\(candidate.range.startLine):\(candidate.range.startColumn)-\(candidate.range.endLine):\(candidate.range.endColumn)"
                guard seenRanges.insert(rangeKey).inserted else { continue }
                let startLine = candidate.range.startLine
                guard !file.suppressionTracker.isSuppressed(ruleId: "code-duplication", line: startLine) else {
                    continue
                }
                result.append(candidate)
            }
        }
        return result
    }

    private func makeCandidate(
        tokens: [TokenSyntax],
        first: CodeBlockItemSyntax,
        last: CodeBlockItemSyntax,
        region: CodeRegionCollector.Region,
        module: String,
        file: SourceFile
    ) -> Candidate? {
        let converter = file.cachedLocationConverter
        let role: DuplicationCodeRole = file.isTestSource ? .test : .production
        let texts = tokens.map(\.text).filter { !$0.isEmpty }
        guard !texts.isEmpty else { return nil }

        var names: [String: Int] = [:]
        let renamed = texts.indices.map { index -> String in
            let text = texts[index]
            if isLiteral(text) { return "<literal>" }
            guard isIdentifier(text), !Self.swiftKeywords.contains(text) else { return text }
            // API/member identities are behavioral evidence, not renameable
            // locals. Keep them stable so different work is not mislabeled as
            // an identifier-renamed clone.
            if (index + 1 < texts.count && texts[index + 1] == "(") ||
                (index > 0 && texts[index - 1] == ".") {
                return text
            }
            let next = names.count
            let identity = names[text, default: next]
            names[text] = identity
            return "<id\(identity)>"
        }
        let structural = texts.map { text -> String in
            if isLiteral(text) { return "<literal>" }
            if isIdentifier(text), !Self.swiftKeywords.contains(text) { return "<id>" }
            return text
        }
        let controlFlow = texts.filter(Self.controlFlowTokens.contains)
        let effects = Set(texts.filter(Self.effectTokens.contains))
            .union(region.declarationEffects)
        let literals = texts.filter(isLiteral)
        var calls: [CallReference] = []
        for index in tokens.indices where index + 1 < tokens.count && tokens[index + 1].text == "(" {
            let text = tokens[index].text
            guard isIdentifier(text), !Self.swiftKeywords.contains(text) else { continue }
            let sourceLocation = converter.location(for: tokens[index].positionAfterSkippingLeadingTrivia)
            calls.append(CallReference(
                name: text,
                location: SemanticTypeResolver.ReferenceLocation(
                    file: file.url.path,
                    line: sourceLocation.line,
                    column: sourceLocation.column,
                    identifier: text
                )
            ))
        }
        let shingles = makeShingles(structural)
        let signature = Array(shingles.sorted().prefix(12))
        let startLocation = converter.location(for: first.positionAfterSkippingLeadingTrivia)
        let endLocation = converter.location(for: last.endPositionBeforeTrailingTrivia)
        let start = Location(file: file.url, line: startLocation.line, column: startLocation.column)
        let end = Location(file: file.url, line: endLocation.line, column: endLocation.column)
        return Candidate(
            file: file,
            range: SourceRange(start: start, end: end),
            symbol: region.symbol,
            module: module,
            role: role,
            isTestEntryPoint: region.isTestEntryPoint,
            declaredContracts: region.declaredContracts,
            exactTokens: texts,
            renamedTokens: renamed,
            exactHash: Candidate.hashTokens(texts),
            renamedHash: Candidate.hashTokens(renamed),
            structuralHash: Candidate.hashTokens(structural),
            controlFlow: controlFlow,
            calls: calls,
            effects: effects,
            literals: literals,
            syntaxShingles: makeShingles(texts),
            shingles: shingles,
            controlFlowShingles: makeShingles(controlFlow),
            signature: signature,
            callNames: Set(calls.map(\.name))
        )
    }

    private func makeViolation(_ packet: DuplicationDecisionPacket) -> Violation? {
        guard let primary = packet.regions.first else { return nil }
        let primaryLocation = Location(
            file: URL(fileURLWithPath: primary.range.file),
            line: primary.range.startLine,
            column: primary.range.startColumn
        )
        let related = packet.regions.dropFirst().map { region in
            Location(
                file: URL(fileURLWithPath: region.range.file),
                line: region.range.startLine,
                column: region.range.startColumn
            )
        }
        return Violation(
            ruleId: "code-duplication",
            category: .duplication,
            severity: .warning,
            message: "\(packet.regions.count) \(packet.classification.rawValue) code regions may share an abstraction (\(packet.confidenceBand.rawValue) confidence)",
            location: primaryLocation,
            relatedLocations: related,
            suggestedFixes: ["Review clone group \(packet.groupId) before extracting or parameterizing shared code."],
            evidence: .advisory,
            provenance: packet.analysisLayersUsed.contains(.semantic) ? .semantic : .syntax,
            gateable: false,
            matchedConstruct: primary.enclosingSymbol,
            supportingContext: [
                "cloneGroupId": packet.groupId,
                "classification": packet.classification.rawValue,
                "confidence": String(format: "%.3f", packet.confidence),
                "occurrences": String(packet.regions.count)
            ],
            duplication: packet,
            stableIdentityKey: packet.groupId
        )
    }

    private func resolvedModule(for file: SourceFile) -> String {
        if let mapped = ConfiguredDependencyPolicy.mappedPath(
            for: file.url,
            relativeTo: projectRoot,
            mappings: moduleMappings
        ) { return mapped }
        if file.moduleName != "Unknown" && !file.moduleName.isEmpty { return file.moduleName }
        let components = file.url.standardizedFileURL.pathComponents
        if let root = components.lastIndex(where: { $0 == "Sources" || $0 == "Tests" }),
           components.indices.contains(root + 1) {
            return components[root + 1]
        }
        return file.url.deletingLastPathComponent().lastPathComponent
    }

    private func isRedundant(
        _ candidate: DuplicationDecisionPacket,
        withAny accepted: [DuplicationDecisionPacket]
    ) -> Bool {
        accepted.contains { existing in
            guard candidate.regions.count <= existing.regions.count else { return false }
            var unmatched = existing.regions
            for region in candidate.regions {
                guard let match = unmatched.firstIndex(where: { other in
                    region.enclosingSymbol == other.enclosingSymbol &&
                        region.module == other.module &&
                        region.role == other.role &&
                        (other.range.contains(region.range) ||
                            region.range.overlaps(with: other.range))
                }) else {
                    return false
                }
                unmatched.remove(at: match)
            }
            return true
        }
    }

    private func representativeRegionSize(_ packet: DuplicationDecisionPacket) -> Int {
        packet.regions.map(\.tokenCount).min() ?? 0
    }

    private func makeShingles(_ tokens: [String]) -> Set<UInt64> {
        guard tokens.count >= 3 else { return [Candidate.hashTokens(tokens)] }
        var result = Set<UInt64>()
        result.reserveCapacity(tokens.count - 2)
        for index in 0...(tokens.count - 3) {
            result.insert(Candidate.hashTokens(tokens[index..<(index + 3)]))
        }
        return result
    }

    private func classificationRank(_ classification: DuplicationClassification) -> Int {
        switch classification {
        case .exact: return 0
        case .renamed: return 1
        case .structural: return 2
        case .behavioral: return 3
        }
    }

    private func evidenceRank(_ classification: DuplicationClassification) -> Int {
        switch classification {
        case .exact, .renamed: return 0
        case .structural, .behavioral: return 1
        }
    }

    private func elapsed(since date: Date) -> String {
        String(format: "%.3f", Date().timeIntervalSince(date))
    }

    private func isIdentifier(_ text: String) -> Bool {
        if let firstByte = text.utf8.first, firstByte < 0x80 {
            guard Self.isASCIIIdentifierHead(firstByte) else { return false }
            var isASCII = true
            for byte in text.utf8.dropFirst() {
                if byte >= 0x80 {
                    isASCII = false
                    break
                }
                guard Self.isASCIIIdentifierBody(byte) else { return false }
            }
            if isASCII { return true }
        }

        guard let first = text.first, first.isLetter || first == "_" else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private func isLiteral(_ text: String) -> Bool {
        guard let firstByte = text.utf8.first else { return false }
        if firstByte < 0x80 {
            return (0x30...0x39).contains(firstByte) ||
                firstByte == 0x22 ||
                text == "true" ||
                text == "false" ||
                text == "nil"
        }
        return text.first?.isNumber == true
    }

    private static func isASCIIIdentifierHead(_ byte: UInt8) -> Bool {
        byte == 0x5f ||
            (0x41...0x5a).contains(byte) ||
            (0x61...0x7a).contains(byte)
    }

    private static func isASCIIIdentifierBody(_ byte: UInt8) -> Bool {
        isASCIIIdentifierHead(byte) || (0x30...0x39).contains(byte)
    }

    private static let controlFlowTokens: Set<String> = [
        "if", "else", "guard", "switch", "case", "default", "for", "while", "repeat",
        "break", "continue", "return", "throw", "catch", "defer"
    ]
    fileprivate static let effectTokens: Set<String> = [
        "async", "await", "throws", "rethrows", "throw", "try", "inout", "mutating", "nonmutating",
        "@MainActor"
    ]
    private static let swiftKeywords: Set<String> = controlFlowTokens.union(effectTokens).union([
        "let", "var", "func", "init", "self", "Self", "super", "as", "is", "in", "where",
        "some", "any", "true", "false", "nil", "do"
    ])
}

private final class CodeRegionCollector: SyntaxVisitor {
    struct Region {
        let statements: [CodeBlockItemSyntax]
        let symbol: String
        let declarationEffects: Set<String>
        let declaredContracts: Set<String>
        let isTestEntryPoint: Bool
    }

    let converter: SourceLocationConverter
    var regions: [Region] = []
    private var isInXCTestCase = false
    private var xctestCaseStack: [Bool] = []

    init(converter: SourceLocationConverter) {
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        xctestCaseStack.append(isInXCTestCase)
        isInXCTestCase = node.inheritanceClause?.inheritedTypes.contains {
            $0.type.trimmedDescription.split(separator: ".").last == "XCTestCase"
        } == true
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        isInXCTestCase = xctestCaseStack.popLast() ?? false
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body, !isSerializationWitness(node) {
            append(
                body,
                symbol: node.name.text,
                declarationText: node.attributes.description + node.signature.description,
                declaredContracts: enclosingDeclaredContracts(of: node),
                isTestEntryPoint: isDeclaredTest(node)
            )
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body,
           !isSerializationWitness(node),
           !isAssignmentOnlyInitializer(body) {
            append(
                body,
                symbol: "init",
                declarationText: node.attributes.description + node.signature.description,
                declaredContracts: enclosingDeclaredContracts(of: node),
                isTestEntryPoint: false
            )
        }
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            append(
                body,
                symbol: node.accessorSpecifier.text,
                declarationText: node.description,
                declaredContracts: enclosingDeclaredContracts(of: node),
                isTestEntryPoint: false
            )
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        let location = converter.location(for: node.positionAfterSkippingLeadingTrivia)
        append(
            node.statements,
            symbol: "closure@\(location.line)",
            declarationText: node.signature?.description ?? "",
            declaredContracts: enclosingDeclaredContracts(of: node),
            isTestEntryPoint: false
        )
        return .visitChildren
    }

    private func append(
        _ body: CodeBlockSyntax,
        symbol: String,
        declarationText: String,
        declaredContracts: Set<String>,
        isTestEntryPoint: Bool
    ) {
        append(
            body.statements,
            symbol: symbol,
            declarationText: declarationText,
            declaredContracts: declaredContracts,
            isTestEntryPoint: isTestEntryPoint
        )
    }

    private func append(
        _ statements: CodeBlockItemListSyntax,
        symbol: String,
        declarationText: String,
        declaredContracts: Set<String>,
        isTestEntryPoint: Bool
    ) {
        regions.append(Region(
            statements: Array(statements),
            symbol: symbol,
            declarationEffects: Set(DuplicationAnalyzer.effectTokens.filter(declarationText.contains)),
            declaredContracts: declaredContracts,
            isTestEntryPoint: isTestEntryPoint
        ))
    }

    private func isDeclaredTest(_ node: FunctionDeclSyntax) -> Bool {
        let hasTestAttribute = node.attributes.contains { element in
            guard case .attribute(let attribute) = element else { return false }
            return attribute.attributeName.trimmedDescription.split(separator: ".").last == "Test"
        }
        if hasTestAttribute { return true }
        return isInXCTestCase &&
            node.name.text.hasPrefix("test") &&
            node.signature.parameterClause.parameters.isEmpty &&
            node.signature.returnClause == nil
    }

    private func enclosingDeclaredContracts(of node: some SyntaxProtocol) -> Set<String> {
        var ancestor = node.parent
        while let current = ancestor {
            if let declaration = current.as(ClassDeclSyntax.self) {
                return declaredContractNames(in: declaration.inheritanceClause)
            }
            if let declaration = current.as(StructDeclSyntax.self) {
                return declaredContractNames(in: declaration.inheritanceClause)
            }
            if let declaration = current.as(EnumDeclSyntax.self) {
                return declaredContractNames(in: declaration.inheritanceClause)
            }
            if let declaration = current.as(ActorDeclSyntax.self) {
                return declaredContractNames(in: declaration.inheritanceClause)
            }
            if let declaration = current.as(ExtensionDeclSyntax.self) {
                return declaredContractNames(in: declaration.inheritanceClause)
            }
            ancestor = current.parent
        }
        return []
    }

    private func declaredContractNames(in clause: InheritanceClauseSyntax?) -> Set<String> {
        Set(clause?.inheritedTypes.map { $0.type.trimmedDescription } ?? [])
    }

    /// Codable witnesses and memberwise-style stored-property initialization
    /// are deliberately repetitive. Extracting them usually obscures the data
    /// contract instead of creating a useful shared implementation.
    private func isSerializationWitness(_ node: FunctionDeclSyntax) -> Bool {
        guard node.name.text == "encode",
              node.signature.parameterClause.parameters.count == 1,
              let parameter = node.signature.parameterClause.parameters.first else {
            return false
        }
        return parameter.firstName.text == "to" &&
            isType(parameter.type.trimmedDescription, named: "Encoder")
    }

    private func isSerializationWitness(_ node: InitializerDeclSyntax) -> Bool {
        guard node.signature.parameterClause.parameters.count == 1,
              let parameter = node.signature.parameterClause.parameters.first else {
            return false
        }
        return parameter.firstName.text == "from" &&
            isType(parameter.type.trimmedDescription, named: "Decoder")
    }

    private func isType(_ spelling: String, named expected: String) -> Bool {
        let withoutExistential = spelling.hasPrefix("any ") ? String(spelling.dropFirst(4)) : spelling
        return withoutExistential.split(separator: ".").last == Substring(expected)
    }

    private func isAssignmentOnlyInitializer(_ body: CodeBlockSyntax) -> Bool {
        !body.statements.isEmpty && body.statements.allSatisfy { statement in
            let tokens = Array(statement.tokens(viewMode: .sourceAccurate))
            guard tokens.count == 5,
                  tokens[0].text == "self",
                  tokens[1].text == ".",
                  tokens[3].text == "=",
                  isIdentifier(tokens[2]),
                  isIdentifier(tokens[4]) else {
                return false
            }
            return true
        }
    }

    private func isIdentifier(_ token: TokenSyntax) -> Bool {
        if case .identifier = token.tokenKind { return true }
        return false
    }
}
