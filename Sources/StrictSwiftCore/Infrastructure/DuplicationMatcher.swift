import Foundation

/// Pure candidate matching for duplication analysis. Candidate discovery and
/// diagnostic policy remain in `DuplicationAnalyzer`; this type owns only the
/// bounded hash/fuzzy matching algorithms.
struct DuplicationMatcher {
    typealias Candidate = DuplicationAnalyzer.Candidate
    typealias Match = DuplicationAnalyzer.Match

    private struct CandidatePair: Hashable {
        let lower: Int
        let upper: Int

        init(_ lhs: Int, _ rhs: Int) {
            lower = min(lhs, rhs)
            upper = max(lhs, rhs)
        }
    }

    private struct DisjointSet {
        private var parent: [Int]

        init(count: Int) {
            parent = Array(0..<count)
        }

        mutating func root(of value: Int) -> Int {
            var current = value
            while parent[current] != current {
                parent[current] = parent[parent[current]]
                current = parent[current]
            }
            return current
        }

        mutating func unite(_ lhs: Int, _ rhs: Int) {
            let left = root(of: lhs)
            let right = root(of: rhs)
            if left != right {
                parent[right] = left
            }
        }
    }

    private struct MatchTotals {
        var syntax = 0.0
        var structure = 0.0
        var controlFlow = 0.0
        var calls = 0.0
        var isEntirelyStructural = true

        mutating func include(_ match: Match) {
            syntax += match.syntax
            structure += match.structure
            controlFlow += match.controlFlow
            calls += match.calls
            isEntirelyStructural = isEntirelyStructural && match.classification == .structural
        }
    }

    private let settings: DuplicationAnalyzer.Settings

    init(settings: DuplicationAnalyzer.Settings) {
        self.settings = settings
    }

    func findMatches(in candidates: [Candidate]) -> [Match] {
        let startedAt = Date()
        var result: [Match] = []
        var claimedPairs = Set<CandidatePair>()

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

        let inverted = makeFuzzyIndex(candidates)
        let proposals = makeFuzzyProposals(from: inverted, candidates: candidates)
        StrictSwiftLogger.debug("Code duplication fuzzy proposals: \(elapsed(since: startedAt))s")
        appendVerifiedFuzzyMatches(
            proposals,
            candidates: candidates,
            claimedPairs: &claimedPairs,
            result: &result
        )
        StrictSwiftLogger.debug("Code duplication fuzzy verification: \(elapsed(since: startedAt))s")
        return result
    }

    func coalescedMatches(_ matches: [Match], candidates: [Candidate]) -> [Match] {
        var result = matches.filter { $0.classification == .exact || $0.classification == .renamed }
        let fuzzy = matches.filter { $0.classification == .structural || $0.classification == .behavioral }
        guard !fuzzy.isEmpty else { return result }

        var components = DisjointSet(count: candidates.count)
        for match in fuzzy where match.indices.count == 2 {
            components.unite(match.indices[0], match.indices[1])
        }

        var edgesByRoot: [Int: [Match]] = [:]
        for match in fuzzy {
            guard let first = match.indices.first else { continue }
            edgesByRoot[components.root(of: first), default: []].append(match)
        }
        for edges in edgesByRoot.values {
            let selected = selectNonOverlappingCandidates(from: edges, candidates: candidates)
            for component in retainedComponents(
                from: edges,
                selected: Set(selected),
                candidates: candidates
            ) {
                result.append(averageMatch(for: component.indices, edges: component.edges))
            }
        }
        return result.sorted { matchPrecedes($0, $1, candidates: candidates) }
    }

    private func makeFuzzyIndex(_ candidates: [Candidate]) -> [FuzzyBand: [Int]] {
        var inverted: [FuzzyBand: [Int]] = [:]
        for (index, candidate) in candidates.enumerated() {
            if candidate.signature.count < 2 {
                for hash in candidate.signature {
                    inverted[FuzzyBand(partition: partition(candidate), first: hash), default: []]
                        .append(index)
                }
                continue
            }

            var offset = 0
            while offset + 1 < candidate.signature.count {
                let band = FuzzyBand(
                    partition: partition(candidate),
                    first: candidate.signature[offset],
                    second: candidate.signature[offset + 1]
                )
                inverted[band, default: []].append(index)
                offset += 2
            }
        }
        return inverted
    }

    private func makeFuzzyProposals(
        from inverted: [FuzzyBand: [Int]],
        candidates: [Candidate]
    ) -> [Int: [Int: Int]] {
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
        return proposals
    }

    private func appendVerifiedFuzzyMatches(
        _ proposals: [Int: [Int: Int]],
        candidates: [Candidate],
        claimedPairs: inout Set<CandidatePair>,
        result: inout [Match]
    ) {
        for left in proposals.keys.sorted() {
            let ranked = proposals[left, default: [:]].sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }.prefix(settings.maxCandidatesPerRegion)
            for (right, _) in ranked {
                let pair = CandidatePair(left, right)
                guard !claimedPairs.contains(pair),
                      let match = fuzzyMatch(left: left, right: right, candidates: candidates) else {
                    continue
                }
                result.append(match)
                claimedPairs.insert(pair)
            }
        }
    }

    private func fuzzyMatch(left: Int, right: Int, candidates: [Candidate]) -> Match? {
        let lhs = candidates[left]
        let rhs = candidates[right]
        // Test bodies intentionally repeat arrange/act/assert and fixture setup.
        // Syntax-only resemblance is too weak to recommend abstraction there;
        // exact and identifier-renamed hashes still flow through the verified
        // grouping paths, and strict users can opt into fuzzy test matching.
        guard settings.analyzeFuzzyTestMatches || lhs.role != .test else { return nil }
        // Constructor bodies are dominated by field normalization and storage
        // order. Fuzzy resemblance there is not evidence that unrelated data
        // contracts should share an abstraction; exact and renamed hash clones
        // still flow through the verified grouping paths above.
        guard lhs.symbol != "init", rhs.symbol != "init" else { return nil }
        let structure = duplicationSetSimilarity(lhs.shingles, rhs.shingles)
        let control = duplicationSetSimilarity(lhs.controlFlowShingles, rhs.controlFlowShingles)
        let calls = duplicationSetSimilarity(lhs.callNames, rhs.callNames)
        let syntax = duplicationSetSimilarity(lhs.syntaxShingles, rhs.syntaxShingles)
        let behavioral = 0.55 * structure + 0.25 * control + 0.20 * calls
        guard structure >= settings.minimumStructuralSimilarity ||
                behavioral >= settings.minimumBehavioralSimilarity else {
            return nil
        }
        return Match(
            indices: [left, right],
            classification: structure >= settings.minimumStructuralSimilarity ? .structural : .behavioral,
            syntax: syntax,
            structure: structure,
            controlFlow: control,
            calls: calls
        )
    }

    private func appendHashGroups(
        candidates: [Candidate],
        hash: (Candidate) -> UInt64,
        classification: DuplicationClassification,
        claimedPairs: inout Set<CandidatePair>,
        result: inout [Match]
    ) {
        let buckets = Dictionary(grouping: candidates.indices) { index in
            HashBucket(partition: partition(candidates[index]), hash: hash(candidates[index]))
        }
        for hashBucket in buckets.values where hashBucket.count > 1 {
            let verifiedBuckets = Dictionary(grouping: hashBucket) { index in
                classification == .exact
                    ? candidates[index].exactTokens
                    : candidates[index].renamedTokens
            }
            for indices in verifiedBuckets.values where indices.count > 1 {
                appendHashMatch(
                    from: indices,
                    candidates: candidates,
                    classification: classification,
                    claimedPairs: &claimedPairs,
                    result: &result
                )
            }
        }
    }

    private func appendHashMatch(
        from indices: [Int],
        candidates: [Candidate],
        classification: DuplicationClassification,
        claimedPairs: inout Set<CandidatePair>,
        result: inout [Match]
    ) {
        let eligibleIndices = indices.sorted().filter { candidateIndex in
            indices.contains { other in
                other != candidateIndex && eligible(candidates[candidateIndex], candidates[other])
            }
        }
        guard eligibleIndices.count > 1 else { return }
        let selected = selectNonOverlappingCandidates(
            from: eligibleIndices,
            candidates: candidates
        )
        guard selected.count > 1 else { return }

        var addsNewPair = false
        for leftOffset in selected.indices {
            for rightOffset in selected.indices where rightOffset > leftOffset {
                let left = selected[leftOffset]
                let right = selected[rightOffset]
                guard eligible(candidates[left], candidates[right]) else { continue }
                if claimedPairs.insert(CandidatePair(left, right)).inserted {
                    addsNewPair = true
                }
            }
        }
        guard addsNewPair else { return }
        result.append(Match(
            indices: selected,
            classification: classification,
            syntax: classification == .exact ? 1 : sequenceSimilarity(
                candidates[selected[0]].exactTokens,
                candidates[selected[1]].exactTokens
            ),
            structure: 1,
            controlFlow: 1,
            calls: duplicationSetSimilarity(
                candidates[selected[0]].callNames,
                candidates[selected[1]].callNames
            )
        ))
    }

    private func selectNonOverlappingCandidates(
        from edges: [Match],
        candidates: [Candidate]
    ) -> [Int] {
        selectNonOverlappingCandidates(
            from: Set(edges.lazy.flatMap(\.indices)).sorted {
                Candidate.precedes(candidates[$0], candidates[$1])
            },
            candidates: candidates
        )
    }

    private func selectNonOverlappingCandidates(
        from orderedIndices: [Int],
        candidates: [Candidate]
    ) -> [Int] {
        var selected: [Int] = []
        for index in orderedIndices {
            let candidate = candidates[index]
            let overlapsSelected = selected.contains { otherIndex in
                let other = candidates[otherIndex]
                return candidate.file.url == other.file.url &&
                    candidate.range.overlaps(with: other.range)
            }
            if !overlapsSelected {
                selected.append(index)
            }
            if selected.count >= settings.maxCandidatesPerRegion + 1 {
                break
            }
        }
        return selected
    }

    private func averageMatch(for indices: [Int], edges: [Match]) -> Match {
        var totals = MatchTotals()
        for edge in edges {
            totals.include(edge)
        }
        let divisor = Double(edges.count)
        return Match(
            indices: indices,
            classification: totals.isEntirelyStructural ? .structural : .behavioral,
            syntax: totals.syntax / divisor,
            structure: totals.structure / divisor,
            controlFlow: totals.controlFlow / divisor,
            calls: totals.calls / divisor
        )
    }

    private func retainedComponents(
        from edges: [Match],
        selected: Set<Int>,
        candidates: [Candidate]
    ) -> [(indices: [Int], edges: [Match])] {
        let retained = edges.filter { edge in
            edge.indices.count == 2 && edge.indices.allSatisfy(selected.contains)
        }
        guard !retained.isEmpty else { return [] }

        var components = DisjointSet(count: candidates.count)
        for edge in retained {
            components.unite(edge.indices[0], edge.indices[1])
        }
        var edgesByRoot: [Int: [Match]] = [:]
        for edge in retained {
            edgesByRoot[components.root(of: edge.indices[0]), default: []].append(edge)
        }
        return edgesByRoot.values.compactMap { componentEdges in
            let indices = Set(componentEdges.flatMap(\.indices)).sorted {
                Candidate.precedes(candidates[$0], candidates[$1])
            }
            guard indices.count > 1 else { return nil }
            return (indices: indices, edges: componentEdges)
        }.sorted { lhs, rhs in
            indicesPrecede(lhs.indices, rhs.indices, candidates: candidates)
        }
    }

    private func matchPrecedes(_ lhs: Match, _ rhs: Match, candidates: [Candidate]) -> Bool {
        indicesPrecede(lhs.indices, rhs.indices, candidates: candidates)
    }

    private func indicesPrecede(_ lhs: [Int], _ rhs: [Int], candidates: [Candidate]) -> Bool {
        let left = lhs.sorted { Candidate.precedes(candidates[$0], candidates[$1]) }
        let right = rhs.sorted { Candidate.precedes(candidates[$0], candidates[$1]) }
        for (leftIndex, rightIndex) in zip(left, right) {
            if leftIndex == rightIndex { continue }
            return Candidate.precedes(candidates[leftIndex], candidates[rightIndex])
        }
        return left.count < right.count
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

    private func sequenceSimilarity(_ lhs: [String], _ rhs: [String]) -> Double {
        guard !lhs.isEmpty || !rhs.isEmpty else { return 1 }
        return duplicationSetSimilarity(makeShingles(lhs), makeShingles(rhs))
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

    private func elapsed(since date: Date) -> String {
        String(format: "%.3f", Date().timeIntervalSince(date))
    }
}

func duplicationSetSimilarity<T: Hashable>(_ lhs: Set<T>, _ rhs: Set<T>) -> Double {
    if lhs.isEmpty && rhs.isEmpty { return 1 }
    let smaller = lhs.count <= rhs.count ? lhs : rhs
    let larger = lhs.count <= rhs.count ? rhs : lhs
    var intersectionCount = 0
    for element in smaller where larger.contains(element) {
        intersectionCount += 1
    }
    return Double(intersectionCount) / Double(lhs.count + rhs.count - intersectionCount)
}

private struct HashBucket: Hashable {
    let partition: String
    let hash: UInt64
}

private struct FuzzyBand: Hashable {
    let partition: String
    let first: UInt64
    let second: UInt64?

    init(partition: String, first: UInt64, second: UInt64? = nil) {
        self.partition = partition
        self.first = first
        self.second = second
    }
}
