import Foundation
import SwiftSyntax

/// Project-scoped repeated-code analysis. Candidate generation is fingerprint
/// based so fuzzy matching does not devolve into an all-pairs comparison.
final class DuplicationAnalyzer: @unchecked Sendable {
    struct Settings: Sendable {
        let minimumTokens: Int
        let minimumStatements: Int
        let minimumStructuralSimilarity: Double
        let minimumBehavioralSimilarity: Double
        let compareAcrossModules: Bool
        let analyzeTests: Bool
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
            excludeGenerated = configuration.parameter("excludeGenerated", defaultValue: true)
            maxCandidatesPerRegion = configuration.parameter("maxCandidatesPerRegion", defaultValue: 64)
        }
    }

    private struct CallReference: Hashable, Sendable {
        let name: String
        let location: SemanticTypeResolver.ReferenceLocation
    }

    private struct Candidate: Sendable {
        let file: SourceFile
        let range: SourceRange
        let symbol: String
        let container: String
        let module: String
        let role: DuplicationCodeRole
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
    }

    private struct Match: Sendable {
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
            .sorted(by: candidateOrder)
        StrictSwiftLogger.debug(
            "Code duplication candidate regions: \(candidates.count) in \(elapsed(since: startedAt))s"
        )
        guard candidates.count > 1 else { return [] }

        let matches = coalescedMatches(findMatches(in: candidates), candidates: candidates)
        let matchedAt = Date()
        StrictSwiftLogger.debug(
            "Code duplication candidate matches: \(matches.count) in \(elapsed(since: startedAt))s"
        )
        var packets: [DuplicationDecisionPacket] = []
        var seenGroups = Set<String>()
        for match in matches {
            let group = match.indices.map { candidates[$0] }.sorted(by: candidateOrder)
            let regionKey = group.map(\.regionIdentity).joined(separator: "|")
            guard seenGroups.insert(regionKey).inserted else { continue }
            packets.append(await makePacket(for: group, match: match, context: context))
        }
        StrictSwiftLogger.debug(
            "Code duplication decision packets: \(packets.count) in \(elapsed(since: matchedAt))s"
        )

        // Prefer maximal regions and stronger classifications when two windows
        // describe the same repeated source. Exact groups are sorted first.
        let ordered = packets.sorted { lhs, rhs in
            if classificationRank(lhs.classification) != classificationRank(rhs.classification) {
                return classificationRank(lhs.classification) < classificationRank(rhs.classification)
            }
            let leftSize = lhs.regions.reduce(0) { $0 + $1.tokenCount }
            let rightSize = rhs.regions.reduce(0) { $0 + $1.tokenCount }
            if leftSize != rightSize { return leftSize > rightSize }
            return lhs.groupId < rhs.groupId
        }
        var accepted: [DuplicationDecisionPacket] = []
        for packet in ordered where !isSubgroup(packet, ofAny: accepted) {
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
        let collector = CodeRegionCollector(sourceFile: file, converter: converter)
        collector.walk(file.tree)
        let module = resolvedModule(for: file)
        let role: DuplicationCodeRole = file.isTestSource ? .test : .production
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
                    symbol: region.symbol,
                    container: region.container,
                    declarationEffects: region.declarationEffects,
                    module: module,
                    role: role,
                    file: file,
                    converter: converter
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
        symbol: String,
        container: String,
        declarationEffects: Set<String>,
        module: String,
        role: DuplicationCodeRole,
        file: SourceFile,
        converter: SourceLocationConverter
    ) -> Candidate? {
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
        let effects = Set(texts.filter(Self.effectTokens.contains)).union(declarationEffects)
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
            symbol: symbol,
            container: container,
            module: module,
            role: role,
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

    private func findMatches(in candidates: [Candidate]) -> [Match] {
        let startedAt = Date()
        var result: [Match] = []
        var claimedPairs = Set<String>()

        appendHashGroups(
            candidates: candidates,
            hash: { $0.exactHash },
            classification: .exact,
            claimedPairs: &claimedPairs,
            result: &result
        )
        StrictSwiftLogger.debug("Code duplication exact grouping: \(elapsed(since: startedAt))s")
        appendHashGroups(
            candidates: candidates,
            hash: { $0.renamedHash },
            classification: .renamed,
            claimedPairs: &claimedPairs,
            result: &result
        )
        StrictSwiftLogger.debug("Code duplication renamed grouping: \(elapsed(since: startedAt))s")

        var inverted: [String: [Int]] = [:]
        for (index, candidate) in candidates.enumerated() {
            if candidate.signature.count < 2 {
                for hash in candidate.signature {
                    inverted["\(partition(candidate))|\(hash)", default: []].append(index)
                }
                continue
            }
            // Locality-sensitive bands avoid the enormous buckets produced by
            // common individual syntax shingles. At the configured high
            // similarity thresholds, a genuine near clone should share at
            // least one adjacent pair from the deterministic min-signature.
            var offset = 0
            while offset + 1 < candidate.signature.count {
                let key = "\(partition(candidate))|\(candidate.signature[offset])|\(candidate.signature[offset + 1])"
                inverted[key, default: []].append(index)
                offset += 2
            }
        }
        var proposals: [Int: [Int: Int]] = [:]
        for indices in inverted.values where indices.count > 1 {
            let ordered = indices.sorted()
            for leftOffset in ordered.indices {
                let upperBound = min(
                    ordered.endIndex,
                    leftOffset + settings.maxCandidatesPerRegion + 1
                )
                guard leftOffset + 1 < upperBound else { continue }
                for rightOffset in (leftOffset + 1)..<upperBound {
                    let left = ordered[leftOffset]
                    let right = ordered[rightOffset]
                    guard eligible(candidates[left], candidates[right]) else { continue }
                    proposals[left, default: [:]][right, default: 0] += 1
                }
            }
        }
        StrictSwiftLogger.debug("Code duplication fuzzy proposals: \(elapsed(since: startedAt))s")
        for left in proposals.keys.sorted() {
            let ranked = proposals[left, default: [:]].sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }.prefix(settings.maxCandidatesPerRegion)
            for (right, _) in ranked {
                let key = pairKey(left, right)
                guard !claimedPairs.contains(key) else { continue }
                let lhs = candidates[left]
                let rhs = candidates[right]
                let structure = jaccard(lhs.shingles, rhs.shingles)
                let control = jaccard(lhs.controlFlowShingles, rhs.controlFlowShingles)
                let calls = jaccard(lhs.callNames, rhs.callNames)
                let syntax = jaccard(lhs.syntaxShingles, rhs.syntaxShingles)
                let behavioral = 0.55 * structure + 0.25 * control + 0.20 * calls
                guard structure >= settings.minimumStructuralSimilarity ||
                        behavioral >= settings.minimumBehavioralSimilarity else { continue }
                let classification: DuplicationClassification = structure >= settings.minimumStructuralSimilarity
                    ? .structural
                    : .behavioral
                result.append(Match(
                    indices: [left, right],
                    classification: classification,
                    syntax: syntax,
                    structure: structure,
                    controlFlow: control,
                    calls: calls
                ))
                claimedPairs.insert(key)
            }
        }
        StrictSwiftLogger.debug("Code duplication fuzzy verification: \(elapsed(since: startedAt))s")
        return result
    }

    private func appendHashGroups(
        candidates: [Candidate],
        hash: (Candidate) -> UInt64,
        classification: DuplicationClassification,
        claimedPairs: inout Set<String>,
        result: inout [Match]
    ) {
        let buckets = Dictionary(grouping: candidates.indices) { index in
            "\(partition(candidates[index]))|\(hash(candidates[index]))"
        }
        for hashBucket in buckets.values where hashBucket.count > 1 {
            let verifiedBuckets = Dictionary(grouping: hashBucket) { index in
                classification == .exact
                    ? candidates[index].exactTokens
                    : candidates[index].renamedTokens
            }
            for indices in verifiedBuckets.values where indices.count > 1 {
            let eligibleIndices = indices.sorted().filter { candidateIndex in
                indices.contains { other in
                    other != candidateIndex && eligible(candidates[candidateIndex], candidates[other])
                }
            }
            guard eligibleIndices.count > 1 else { continue }
            var selected: [Int] = []
            for index in eligibleIndices {
                let candidate = candidates[index]
                let overlaps = selected.contains { existingIndex in
                    let existing = candidates[existingIndex]
                    return candidate.file.url == existing.file.url &&
                        candidate.range.overlaps(with: existing.range)
                }
                if !overlaps { selected.append(index) }
                if selected.count >= settings.maxCandidatesPerRegion + 1 { break }
            }
            guard selected.count > 1 else { continue }
            var addsNewPair = false
            for leftOffset in selected.indices {
                for rightOffset in selected.indices where rightOffset > leftOffset {
                    let left = selected[leftOffset]
                    let right = selected[rightOffset]
                    guard eligible(candidates[left], candidates[right]) else { continue }
                    if claimedPairs.insert(pairKey(left, right)).inserted { addsNewPair = true }
                }
            }
            guard addsNewPair else { continue }
            result.append(Match(
                indices: selected,
                classification: classification,
                syntax: classification == .exact ? 1 : sequenceSimilarity(
                    candidates[selected[0]].exactTokens,
                    candidates[selected[1]].exactTokens
                ),
                structure: 1,
                controlFlow: 1,
                calls: jaccard(candidates[selected[0]].callNames, candidates[selected[1]].callNames)
            ))
            }
        }
    }

    private func coalescedMatches(_ matches: [Match], candidates: [Candidate]) -> [Match] {
        var result = matches.filter { $0.classification == .exact || $0.classification == .renamed }
        let fuzzy = matches.filter { $0.classification == .structural || $0.classification == .behavioral }
        guard !fuzzy.isEmpty else { return result }

        var parent = Array(candidates.indices)
        func root(_ value: Int, parent: inout [Int]) -> Int {
            var current = value
            while parent[current] != current {
                parent[current] = parent[parent[current]]
                current = parent[current]
            }
            return current
        }
        func unite(_ lhs: Int, _ rhs: Int, parent: inout [Int]) {
            let left = root(lhs, parent: &parent)
            let right = root(rhs, parent: &parent)
            if left != right { parent[right] = left }
        }
        for match in fuzzy where match.indices.count == 2 {
            unite(match.indices[0], match.indices[1], parent: &parent)
        }

        var edgesByRoot: [Int: [Match]] = [:]
        for match in fuzzy {
            guard let first = match.indices.first else { continue }
            edgesByRoot[root(first, parent: &parent), default: []].append(match)
        }
        for edges in edgesByRoot.values {
            let allIndices = Set(edges.flatMap(\.indices))
            var selected: [Int] = []
            for index in allIndices.sorted(by: { candidateOrder(candidates[$0], candidates[$1]) }) {
                let candidate = candidates[index]
                let overlapsSelected = selected.contains { otherIndex in
                    let other = candidates[otherIndex]
                    return candidate.file.url == other.file.url &&
                        candidate.range.overlaps(with: other.range)
                }
                if !overlapsSelected { selected.append(index) }
                if selected.count >= settings.maxCandidatesPerRegion + 1 { break }
            }
            guard selected.count > 1 else { continue }
            let classification: DuplicationClassification = edges.allSatisfy {
                $0.classification == .structural
            } ? .structural : .behavioral
            result.append(Match(
                indices: selected,
                classification: classification,
                syntax: edges.map(\.syntax).reduce(0, +) / Double(edges.count),
                structure: edges.map(\.structure).reduce(0, +) / Double(edges.count),
                controlFlow: edges.map(\.controlFlow).reduce(0, +) / Double(edges.count),
                calls: edges.map(\.calls).reduce(0, +) / Double(edges.count)
            ))
        }
        return result
    }

    private func makePacket(
        for candidates: [Candidate],
        match: Match,
        context: AnalysisContext
    ) async -> DuplicationDecisionPacket {
        let semantic = await semanticEvidence(for: candidates, context: context)
        let typeScore = semantic.score
        let semanticCoverage = semantic.coverage
        let base = 0.35 * match.structure + 0.25 * match.controlFlow +
            0.20 * match.calls + 0.20 * match.syntax
        let confidence = min(1, max(0, typeScore.map { base * 0.85 + $0 * 0.15 } ?? base * 0.92))
        let band: DuplicationConfidenceBand = confidence >= 0.90 ? .high : (confidence >= 0.78 ? .medium : .low)
        let groupId = Candidate.hex(Candidate.hash(
            candidates.map(\.stableRegionIdentity).sorted().joined(separator: "|")
        ))
        let regions = candidates.map { candidate in
            DuplicationRegion(
                id: candidate.regionIdentity,
                range: candidate.range,
                enclosingSymbol: candidate.symbol,
                module: candidate.module,
                role: candidate.role,
                tokenCount: candidate.tokenCount
            )
        }
        let differences = describeDifferences(candidates)
        var cautions: [String] = []
        if Set(candidates.map(\.effects)).count > 1 {
            cautions.append("Effect or concurrency markers differ between occurrences.")
        }
        if Set(candidates.map(\.module)).count > 1 {
            cautions.append("Occurrences cross module boundaries; ownership must be chosen deliberately.")
        }
        if candidates.contains(where: { $0.literals.count > 2 }) && match.classification != .exact {
            cautions.append("Literal differences may encode distinct business policy.")
        }
        var limitations: [String] = []
        if semanticCoverage == 0 {
            limitations.append("SourceKit/index identities were unavailable; confidence uses syntax and control-flow evidence only.")
        } else if semanticCoverage < 1 {
            limitations.append("Only part of the referenced API surface resolved semantically.")
        }
        if candidates.count > 2 && (match.classification == .structural || match.classification == .behavioral) {
            limitations.append("The clone group is transitively clustered; review pairwise differences before extracting it.")
        }
        limitations.append("Similarity is a review signal, not proof of behavioral equivalence.")
        let recommendation: DuplicationRecommendation
        if !cautions.isEmpty && confidence < 0.86 {
            recommendation = .likelyIntentional
        } else if differences.contains(where: { $0.kind == "literal" || $0.kind == "call" }) {
            recommendation = .reviewParameterization
        } else {
            recommendation = .reviewExtraction
        }
        return DuplicationDecisionPacket(
            groupId: groupId,
            classification: match.classification,
            confidence: confidence,
            confidenceBand: band,
            evidence: DuplicationSimilarityEvidence(
                syntax: match.syntax,
                structure: match.structure,
                controlFlow: match.controlFlow,
                calls: match.calls,
                types: typeScore,
                semanticResolutionCoverage: semanticCoverage
            ),
            analysisLayersUsed: semanticCoverage > 0 ? [.syntax, .semantic] : [.syntax],
            regions: regions,
            differences: differences,
            extractionSignals: [
                "\(regions.count) occurrences share a repeated extraction candidate.",
                "Control-flow similarity is \(percentage(match.controlFlow)).",
                "Call-surface similarity is \(percentage(match.calls))."
            ],
            cautionSignals: cautions,
            limitations: limitations,
            recommendation: recommendation,
            validationGuidance: [
                "Run tests covering every enclosing symbol before and after extraction.",
                "Preserve evaluation order, throwing behavior, and actor isolation.",
                "Review differing calls and literals before selecting parameters."
            ]
        )
    }

    private func semanticEvidence(
        for candidates: [Candidate],
        context: AnalysisContext
    ) async -> (score: Double?, coverage: Double) {
        guard context.capabilities.contains(.semantic), let resolver = context.semanticResolver else {
            return (nil, 0)
        }
        let references = Array(Set(candidates.flatMap(\.calls).map(\.location)))
        guard !references.isEmpty else { return (nil, 0) }
        let resolved = await resolver.resolveTypes(at: references)
        let coverage = Double(resolved.count) / Double(references.count)
        var identitiesByCandidate: [Set<String>] = []
        for candidate in candidates {
            identitiesByCandidate.append(Set(candidate.calls.compactMap { call in
                guard let type = resolved[call.location] else { return nil }
                return type.declarationUSR ?? type.fullyQualifiedName
            }))
        }
        guard let first = identitiesByCandidate.first else { return (nil, coverage) }
        let comparisons = identitiesByCandidate.dropFirst().map { jaccard(first, $0) }
        return (comparisons.isEmpty ? nil : comparisons.reduce(0, +) / Double(comparisons.count), coverage)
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

    private func partition(_ candidate: Candidate) -> String {
        let module = settings.compareAcrossModules ? "*" : candidate.module
        return "\(module)|\(candidate.role.rawValue)"
    }

    private func eligible(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        guard partition(lhs) == partition(rhs) else { return false }
        if lhs.file.url == rhs.file.url && lhs.range.overlaps(with: rhs.range) {
            return false
        }
        let larger = max(lhs.tokenCount, rhs.tokenCount)
        let smaller = min(lhs.tokenCount, rhs.tokenCount)
        return larger == 0 || Double(smaller) / Double(larger) >= 0.70
    }

    private func describeDifferences(_ candidates: [Candidate]) -> [DuplicationDifference] {
        guard let first = candidates.first else { return [] }
        var result: [DuplicationDifference] = []
        if candidates.dropFirst().contains(where: { $0.callNames != first.callNames }) {
            result.append(DuplicationDifference(kind: "call", summary: "Referenced call names differ between occurrences."))
        }
        if candidates.dropFirst().contains(where: { $0.literals != first.literals }) {
            result.append(DuplicationDifference(kind: "literal", summary: "Literal values or literal positions differ."))
        }
        if candidates.dropFirst().contains(where: { $0.effects != first.effects }) {
            result.append(DuplicationDifference(kind: "effect", summary: "async/await, throwing, mutation, or isolation-related tokens differ."))
        }
        if candidates.dropFirst().contains(where: { $0.controlFlow != first.controlFlow }) {
            result.append(DuplicationDifference(kind: "control-flow", summary: "Control-flow token sequences differ."))
        }
        return result
    }

    private func isSubgroup(_ candidate: DuplicationDecisionPacket, ofAny accepted: [DuplicationDecisionPacket]) -> Bool {
        accepted.contains { existing in
            guard candidate.regions.count == existing.regions.count else { return false }
            return candidate.regions.allSatisfy { region in
                existing.regions.contains { other in other.range.contains(region.range) }
            }
        }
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

    private func sequenceSimilarity(_ lhs: [String], _ rhs: [String]) -> Double {
        guard !lhs.isEmpty || !rhs.isEmpty else { return 1 }
        let left = makeShingles(lhs)
        let right = makeShingles(rhs)
        return jaccard(left, right)
    }

    private func jaccard<T: Hashable>(_ lhs: Set<T>, _ rhs: Set<T>) -> Double {
        if lhs.isEmpty && rhs.isEmpty { return 1 }
        let smaller: Set<T>
        let larger: Set<T>
        if lhs.count <= rhs.count {
            smaller = lhs
            larger = rhs
        } else {
            smaller = rhs
            larger = lhs
        }

        var intersectionCount = 0
        for element in smaller where larger.contains(element) {
            intersectionCount += 1
        }
        let unionCount = lhs.count + rhs.count - intersectionCount
        return Double(intersectionCount) / Double(unionCount)
    }

    private func pairKey(_ lhs: Int, _ rhs: Int) -> String { "\(min(lhs, rhs))|\(max(lhs, rhs))" }

    private func candidateOrder(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.file.url.path != rhs.file.url.path { return lhs.file.url.path < rhs.file.url.path }
        if lhs.range.startLine != rhs.range.startLine { return lhs.range.startLine < rhs.range.startLine }
        if lhs.range.startColumn != rhs.range.startColumn { return lhs.range.startColumn < rhs.range.startColumn }
        return lhs.range.endLine < rhs.range.endLine
    }

    private func classificationRank(_ classification: DuplicationClassification) -> Int {
        switch classification {
        case .exact: return 0
        case .renamed: return 1
        case .structural: return 2
        case .behavioral: return 3
        }
    }

    private func percentage(_ value: Double) -> String { String(format: "%.0f%%", value * 100) }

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
        let container: String
        let declarationEffects: Set<String>
    }

    let sourceFile: SourceFile
    let converter: SourceLocationConverter
    var regions: [Region] = []

    init(sourceFile: SourceFile, converter: SourceLocationConverter) {
        self.sourceFile = sourceFile
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            append(
                body,
                symbol: node.name.text,
                declarationText: node.attributes.description + node.signature.description
            )
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            append(
                body,
                symbol: "init",
                declarationText: node.attributes.description + node.signature.description
            )
        }
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            append(body, symbol: node.accessorSpecifier.text, declarationText: node.description)
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        let location = converter.location(for: node.positionAfterSkippingLeadingTrivia)
        append(
            node.statements,
            symbol: "closure@\(location.line)",
            position: node.position,
            declarationText: node.signature?.description ?? ""
        )
        return .visitChildren
    }

    private func append(_ body: CodeBlockSyntax, symbol: String, declarationText: String) {
        append(
            body.statements,
            symbol: symbol,
            position: body.position,
            declarationText: declarationText
        )
    }

    private func append(
        _ statements: CodeBlockItemListSyntax,
        symbol: String,
        position: AbsolutePosition,
        declarationText: String
    ) {
        let location = converter.location(for: position)
        regions.append(Region(
            statements: Array(statements),
            symbol: symbol,
            container: "\(sourceFile.url.path):\(location.line):\(location.column)",
            declarationEffects: Set(DuplicationAnalyzer.effectTokens.filter(declarationText.contains))
        ))
    }
}
