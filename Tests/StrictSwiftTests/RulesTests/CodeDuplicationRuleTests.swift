import XCTest
@testable import SwiftAssistCore

final class CodeDuplicationRuleTests: XCTestCase {
    func testExactCloneProducesOneTypedProjectFinding() async throws {
        let fixture = makeFixture(secondBody: sharedBody)
        let violations = await analyze(fixture.files, configuration: testConfiguration())

        let finding = try XCTUnwrap(violations.first)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(finding.ruleId, "code-duplication")
        XCTAssertFalse(finding.gateable)
        XCTAssertEqual(finding.evidence, .advisory)
        XCTAssertEqual(finding.duplication?.classification, .exact)
        XCTAssertEqual(finding.duplication?.regions.count, 2)
        XCTAssertEqual(finding.relatedLocations.count, 1)
        XCTAssertEqual(finding.stableIdentityKey, finding.duplication?.groupId)
        XCTAssertEqual(finding.duplication?.evidence.semanticResolutionCoverage, 0)
        XCTAssertTrue(
            finding.duplication?.limitations.contains(where: { $0.contains("SourceKit/index") }) == true
        )
    }

    func testRenamedLocalsAndLiteralsAreClassifiedAsRenamed() async throws {
        let renamed = """
        let input = load()
        validate(input)
        let mapped = transform(input)
        persist(mapped)
        log(mapped)
        finish(99)
        """
        let fixture = makeFixture(secondBody: renamed)
        let violations = await analyze(fixture.files, configuration: testConfiguration())

        XCTAssertEqual(violations.first?.duplication?.classification, .renamed)
        XCTAssertEqual(violations.first?.duplication?.recommendation, .reviewParameterization)
    }

    func testRenamedCloneFamilySubsumesItsExactSubset() async throws {
        let renamed = """
        let input = load()
        validate(input)
        let mapped = transform(input)
        persist(mapped)
        log(mapped)
        finish(99)
        """
        let fixture = makeFixture(secondBody: sharedBody)
        let third = SourceFile(
            url: fixture.root.appendingPathComponent("Sources/App/Third.swift"),
            source: wrappedFunction(name: "third", body: renamed)
        )

        let violations = await analyze(
            fixture.files + [third],
            configuration: testConfiguration()
        )

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.duplication?.classification, .renamed)
        XCTAssertEqual(violations.first?.duplication?.regions.count, 3)
    }

    func testUnicodeIdentifiersStillParticipateInRenamedCloneDetection() async throws {
        let first = """
        let café = load()
        validate(café)
        let résultat = transform(café)
        persist(résultat)
        log(résultat)
        finish(42)
        """
        let second = """
        let entrée = load()
        validate(entrée)
        let sortie = transform(entrée)
        persist(sortie)
        log(sortie)
        finish(99)
        """
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationUnicodeTests")
        let files = [
            SourceFile(
                url: root.appendingPathComponent("Sources/App/First.swift"),
                source: wrappedFunction(name: "first", body: first)
            ),
            SourceFile(
                url: root.appendingPathComponent("Sources/App/Second.swift"),
                source: wrappedFunction(name: "second", body: second)
            )
        ]

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertEqual(violations.first?.duplication?.classification, .renamed)
    }

    func testDifferentModulesAreNotComparedByDefault() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationModules")
        let first = SourceFile(
            url: root.appendingPathComponent("Sources/Alpha/First.swift"),
            source: wrappedFunction(name: "first", body: sharedBody)
        )
        let second = SourceFile(
            url: root.appendingPathComponent("Sources/Beta/Second.swift"),
            source: wrappedFunction(name: "second", body: sharedBody)
        )

        let violations = await analyze([first, second], configuration: testConfiguration())
        XCTAssertTrue(violations.isEmpty)
    }

    func testCrossModuleComparisonCanBeEnabledExplicitly() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationModules")
        let first = SourceFile(
            url: root.appendingPathComponent("Sources/Alpha/First.swift"),
            source: wrappedFunction(name: "first", body: sharedBody)
        )
        let second = SourceFile(
            url: root.appendingPathComponent("Sources/Beta/Second.swift"),
            source: wrappedFunction(name: "second", body: sharedBody)
        )

        let violations = await analyze(
            [first, second],
            configuration: testConfiguration(compareAcrossModules: true)
        )
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(
            violations[0].duplication?.cautionSignals.contains(where: { $0.contains("module") }) == true
        )
    }

    func testOverlappingWindowsProduceOneReviewLeadPerRepeatedRegion() async throws {
        let firstBody = """
        firstOnlyStart()
        let value = load()
        validate(value)
        let result = transform(value)
        persist(result)
        log(result)
        firstOnlyEnd()
        """
        let secondBody = """
        secondOnlyStart()
        let value = load()
        validate(value)
        let result = transform(value)
        persist(result)
        log(result)
        secondOnlyEnd()
        """
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationOverlapTests")
        let files = [
            SourceFile(
                url: root.appendingPathComponent("Sources/App/First.swift"),
                source: wrappedFunction(name: "first", body: firstBody)
            ),
            SourceFile(
                url: root.appendingPathComponent("Sources/App/Second.swift"),
                source: wrappedFunction(name: "second", body: secondBody)
            )
        ]

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.duplication?.classification, .exact)
    }

    func testOverlappingGroupsPreferTheLargestRepeatedRegion() async throws {
        let repeated = """
        let value = load()
        validate(value)
        let result = transform(value)
        persist(result)
        log(result)
        finish(result)
        """
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationMaximalRegionTests")
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Sources/App/\(name).swift"),
                source: wrappedFunction(
                    name: name.lowercased(),
                    body: "begin()\n\(repeated)\nend()"
                )
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        let region = try XCTUnwrap(violations.first?.duplication?.regions.first)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(region.range.startLine, 2)
        XCTAssertEqual(region.range.endLine, 9)
    }

    func testRedundancyCheckKeepsDistinctFilesWithSameSymbolAndRanges() async throws {
        let alphaBody = """
        let payload = alphaLoad()
        alphaValidate(payload)
        let result = alphaTransform(payload)
        alphaPersist(result)
        alphaAudit(result)
        alphaFinish(result)
        """
        let betaBody = """
        betaBegin()
        if betaReady() {
            betaExecute()
        }
        for item in betaItems() {
            betaStore(item)
        }
        betaFinalize()
        """
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationTests")
        let files = [
            ("AlphaOne.swift", alphaBody),
            ("AlphaTwo.swift", alphaBody),
            ("BetaOne.swift", betaBody),
            ("BetaTwo.swift", betaBody),
        ].map { name, body in
            SourceFile(
                url: root.appendingPathComponent("Sources/App/\(name)"),
                source: wrappedFunction(name: "run", body: body)
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertEqual(violations.count, 2)
        XCTAssertEqual(Set(violations.compactMap(\.duplication?.groupId)).count, 2)
    }

    func testFuzzyCoalescingExcludesEdgesThroughRejectedOverlaps() {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationMatcherTests")
        let first = SourceFile(
            url: root.appendingPathComponent("Sources/App/First.swift"),
            source: "func first() {}\n"
        )
        let second = SourceFile(
            url: root.appendingPathComponent("Sources/App/Second.swift"),
            source: "func second() {}\n"
        )
        let third = SourceFile(
            url: root.appendingPathComponent("Sources/App/Third.swift"),
            source: "func third() {}\n"
        )
        let candidates = [
            matcherCandidate(file: first, line: 1, endLine: 4, symbol: "first"),
            matcherCandidate(file: first, line: 2, endLine: 5, symbol: "firstOverlap"),
            matcherCandidate(file: second, line: 1, endLine: 4, symbol: "second"),
            matcherCandidate(file: third, line: 1, endLine: 4, symbol: "third"),
        ]
        let matches = [
            matcherMatch([0, 2], syntax: 0.90),
            matcherMatch([1, 2], syntax: 0.10),
            matcherMatch([1, 3], syntax: 0.10),
        ]
        let configuration = testConfiguration()
        let settings = DuplicationAnalyzer.Settings(
            configuration.configuration(for: "code-duplication")
        )

        let result = DuplicationMatcher(settings: settings).coalescedMatches(
            matches,
            candidates: candidates
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.indices, [0, 2])
        XCTAssertEqual(try XCTUnwrap(result.first?.syntax), 0.90, accuracy: 0.000_001)
    }

    func testStructuralDecisionPacketReportsResidualSyntaxDifferences() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationPacketTests")
        let firstFile = SourceFile(
            url: root.appendingPathComponent("Sources/App/First.swift"),
            source: "func first() {}\n"
        )
        let secondFile = SourceFile(
            url: root.appendingPathComponent("Sources/App/Second.swift"),
            source: "func second() {}\n"
        )
        let candidates = [
            matcherCandidate(
                file: firstFile,
                line: 1,
                endLine: 4,
                symbol: "first",
                exactTokens: ["if", "lhs", ".", "file", "!=", "rhs", ".", "file"]
            ),
            matcherCandidate(
                file: secondFile,
                line: 1,
                endLine: 4,
                symbol: "second",
                exactTokens: ["if", "lhs", ".", "invocation", "!=", "rhs", ".", "invocation"]
            ),
        ]
        let context = AnalysisContext(
            sourceFiles: [firstFile, secondFile],
            workspace: root,
            configuration: testConfiguration()
        )

        let packet = await DuplicationPacketBuilder(context: context).makePacket(
            for: candidates,
            match: matcherMatch([0, 1], syntax: 0.80)
        )
        let difference = try XCTUnwrap(packet.differences.first)

        XCTAssertEqual(packet.differences.map(\.kind), ["syntax"])
        XCTAssertTrue(difference.summary.contains("tracked calls, literals, effects, and control flow"))
    }

    func testLikelyIntentionalCrossModuleSimilarityAbstains() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationIntentionalTests")
        let secondBody = """
        let input = fetch()
        check(input)
        let mapped = mapValue(input)
        store(mapped)
        audit(mapped)
        complete(99)
        """
        let files = [
            SourceFile(
                url: root.appendingPathComponent("Sources/Alpha/First.swift"),
                source: wrappedFunction(name: "first", body: sharedBody)
            ),
            SourceFile(
                url: root.appendingPathComponent("Sources/Beta/Second.swift"),
                source: wrappedFunction(name: "second", body: secondBody)
            )
        ]

        let violations = await analyze(
            files,
            configuration: testConfiguration(compareAcrossModules: true)
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testLowConfidenceFuzzySimilarityAbstains() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationLowConfidenceTests")
        let secondBody = """
        let input = fetch()
        check(input)
        let mapped = mapValue(input)
        store(mapped)
        audit(mapped)
        complete(99)
        """
        let files = [
            SourceFile(
                url: root.appendingPathComponent("Sources/App/First.swift"),
                source: wrappedFunction(name: "first", body: sharedBody)
            ),
            SourceFile(
                url: root.appendingPathComponent("Sources/App/Second.swift"),
                source: wrappedFunction(name: "second", body: secondBody)
            )
        ]

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testCodableWitnessBoilerplateIsNotAnExtractionLead() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationCodableTests")
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Sources/App/\(name).swift"),
                source: """
                import Foundation
                struct \(name): Encodable {
                    let identifier: String
                    let count: Int
                    let enabled: Bool

                    func encode(to encoder: any Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(identifier, forKey: .identifier)
                        try container.encode(count, forKey: .count)
                        try container.encode(enabled, forKey: .enabled)
                    }

                    enum CodingKeys: String, CodingKey {
                        case identifier, count, enabled
                    }
                }
                """
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testAssignmentOnlyInitializersAreNotExtractionLeads() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationInitializerTests")
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Sources/App/\(name).swift"),
                source: """
                struct \(name) {
                    let identifier: String
                    let count: Int
                    let enabled: Bool

                    init(identifier: String, count: Int, enabled: Bool) {
                        self.identifier = identifier
                        self.count = count
                        self.enabled = enabled
                    }
                }
                """
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testFuzzyInitializerNormalizationIsNotAnExtractionLead() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationInitializerTests")
        let first = SourceFile(
            url: root.appendingPathComponent("Sources/App/First.swift"),
            source: """
            struct First {
                init(values: [String], tags: [String], createdAt: Date) {
                    self.values = Array(Set(values)).sorted()
                    self.tags = Array(Set(tags)).sorted()
                    self.createdAt = normalize(createdAt)
                }
            }
            """
        )
        let second = SourceFile(
            url: root.appendingPathComponent("Sources/App/Second.swift"),
            source: """
            struct Second {
                init(paths: [String], labels: [String], updatedAt: Date) {
                    self.paths = Array(Set(paths)).sorted()
                    self.labels = Array(Set(labels)).sorted()
                    self.updatedAt = canonicalize(updatedAt)
                }
            }
            """
        )

        let violations = await analyze([first, second], configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testHighConfidenceFuzzySimilarityProducesReviewEvidence() async throws {
        let secondBody = """
        let value = fetch()
        validate(value)
        let result = transform(value)
        archive(result)
        log(result)
        finish(42)
        """
        let fixture = makeFixture(secondBody: secondBody)

        let violations = await analyze(fixture.files, configuration: testConfiguration())

        let packet = try XCTUnwrap(violations.first?.duplication)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(packet.classification, .structural)
        XCTAssertEqual(packet.confidenceBand, .medium)
        XCTAssertEqual(packet.recommendation, .reviewParameterization)
        XCTAssertTrue(packet.differences.contains(where: { $0.kind == "call" }))
    }

    func testFuzzyProtocolWitnessScaffoldingAbstains() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationWitnessTests")
        let files = [
            SourceFile(
                url: root.appendingPathComponent("Sources/App/First.swift"),
                source: """
                struct First: Worker {
                    func execute() {
                        let value = load()
                        validate(value)
                        let result = transform(value)
                        persist(result)
                        log(result)
                        finish(42)
                    }
                }
                """
            ),
            SourceFile(
                url: root.appendingPathComponent("Sources/App/Second.swift"),
                source: """
                struct Second: Worker {
                    func execute() {
                        let value = fetch()
                        validate(value)
                        let result = transform(value)
                        archive(result)
                        log(result)
                        finish(42)
                    }
                }
                """
            )
        ]

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testExactProtocolWitnessClonesStillProduceAReviewLead() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationWitnessTests")
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Sources/App/\(name).swift"),
                source: """
                struct \(name): Worker {
                    func execute() {
                        let value = load()
                        validate(value)
                        let result = transform(value)
                        persist(result)
                        log(result)
                        finish(42)
                    }
                }
                """
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertEqual(violations.first?.duplication?.classification, .exact)
    }

    func testRuleDescriptorPublishesTypedDefaultsAndStaysAdvisory() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "code-duplication")
        )
        let options = Dictionary(uniqueKeysWithValues: descriptor.options.map { ($0.name, $0) })
        XCTAssertEqual(descriptor.category, .duplication)
        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertFalse(descriptor.gateable)
        XCTAssertTrue(descriptor.enabledByDefault)
        XCTAssertEqual(options["minimumTokens"]?.defaultValue, .integerValue(50))
        XCTAssertEqual(options["minimumStructuralSimilarity"]?.defaultValue, .doubleValue(0.82))
        XCTAssertEqual(options["compareAcrossModules"]?.defaultValue, .booleanValue(false))
        XCTAssertEqual(options["analyzeFuzzyTestMatches"]?.defaultValue, .booleanValue(false))
    }

    func testSimilarityThresholdOutsideUnitIntervalIsRejected() {
        let invalid = testConfiguration().withRuleParameter(
            "code-duplication",
            "minimumStructuralSimilarity",
            value: 1.01
        )
        XCTAssertThrowsError(try invalid.validate())
    }

    func testAgentSchemaV4CarriesDecisionPacketAndRanges() async throws {
        let fixture = makeFixture(secondBody: sharedBody)
        let violations = await analyze(fixture.files, configuration: testConfiguration())
        let output = try AgentReporter().generateReport(violations)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        )
        XCTAssertEqual(object["schemaVersion"] as? Int, 5)
        let findings = try XCTUnwrap(object["violations"] as? [[String: Any]])
        let packet = try XCTUnwrap(findings.first?["decisionPacket"] as? [String: Any])
        XCTAssertEqual(packet["classification"] as? String, "exact")
        XCTAssertNotNil(packet["evidence"])
        XCTAssertEqual((packet["regions"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual((findings.first?["relatedLocations"] as? [[String: Any]])?.count, 1)
    }

    func testGroupIdentitySurvivesUnrelatedLineMovement() async throws {
        let original = makeFixture(secondBody: sharedBody)
        let originalFinding = await analyze(original.files, configuration: testConfiguration())

        let root = original.root
        let shifted = [
            SourceFile(
                url: root.appendingPathComponent("Sources/App/First.swift"),
                source: "// unrelated header\n\n" + wrappedFunction(name: "first", body: sharedBody)
            ),
            SourceFile(
                url: root.appendingPathComponent("Sources/App/Second.swift"),
                source: "// another header\n" + wrappedFunction(name: "second", body: sharedBody)
            )
        ]
        let shiftedFinding = await analyze(shifted, configuration: testConfiguration())

        XCTAssertEqual(
            originalFinding.first?.duplication?.groupId,
            shiftedFinding.first?.duplication?.groupId
        )
        XCTAssertEqual(originalFinding.first?.stableId, shiftedFinding.first?.stableId)
    }

    let sharedBody = """
    let value = load()
    validate(value)
    let result = transform(value)
    persist(result)
    log(result)
    finish(42)
    """

    private func makeFixture(secondBody: String) -> (files: [SourceFile], root: URL) {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationTests")
        let first = SourceFile(
            url: root.appendingPathComponent("Sources/App/First.swift"),
            source: wrappedFunction(name: "first", body: sharedBody)
        )
        let second = SourceFile(
            url: root.appendingPathComponent("Sources/App/Second.swift"),
            source: wrappedFunction(name: "second", body: secondBody)
        )
        return ([first, second], root)
    }

    func wrappedFunction(name: String, body: String) -> String {
        """
        func \(name)() {
        \(body)
        }
        """
    }

    func testConfiguration(
        compareAcrossModules: Bool = false,
        analyzeFuzzyTestMatches: Bool = false
    ) -> Configuration {
        Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "code-duplication": RuleSpecificConfiguration(
                        ruleId: "code-duplication",
                        parameters: [
                            "minimumTokens": .integerValue(12),
                            "minimumStatements": .integerValue(3),
                            "minimumStructuralSimilarity": .doubleValue(0.70),
                            "minimumBehavioralSimilarity": .doubleValue(0.70),
                            "compareAcrossModules": .booleanValue(compareAcrossModules),
                            "analyzeTests": .booleanValue(true),
                            "analyzeFuzzyTestMatches": .booleanValue(analyzeFuzzyTestMatches),
                            "excludeGenerated": .booleanValue(true),
                            "maxCandidatesPerRegion": .integerValue(32)
                        ]
                    )
                ],
                scopeSettings: ScopeConfiguration(scope: .all, testPolicy: .strict)
            ),
            semanticMode: .off
        )
    }

    private func matcherCandidate(
        file: SourceFile,
        line: Int,
        endLine: Int,
        symbol: String,
        exactTokens: [String] = ["let", "value", "=", "work", "(", ")"]
    ) -> DuplicationAnalyzer.Candidate {
        return DuplicationAnalyzer.Candidate(
            file: file,
            range: SourceRange(
                startLine: line,
                startColumn: 1,
                endLine: endLine,
                endColumn: 1,
                file: file.url.path
            ),
            symbol: symbol,
            module: "App",
            role: .production,
            isTestEntryPoint: false,
            declaredContracts: [],
            exactTokens: exactTokens,
            renamedTokens: exactTokens,
            exactHash: 1,
            renamedHash: 1,
            structuralHash: UInt64(line),
            controlFlow: [],
            calls: [],
            effects: [],
            literals: [],
            syntaxShingles: [1],
            shingles: [1],
            controlFlowShingles: [],
            signature: [1],
            callNames: []
        )
    }

    private func matcherMatch(
        _ indices: [Int],
        syntax: Double
    ) -> DuplicationAnalyzer.Match {
        DuplicationAnalyzer.Match(
            indices: indices,
            classification: .structural,
            syntax: syntax,
            structure: syntax,
            controlFlow: syntax,
            calls: syntax
        )
    }

    func analyze(
        _ files: [SourceFile],
        configuration: Configuration
    ) async -> [Violation] {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationTests")
        let context = AnalysisContext(sourceFiles: files, workspace: root, configuration: configuration)
        guard let owner = context.canonicalSourceFile else { return [] }
        return await CodeDuplicationRule().analyze(owner, in: context)
    }
}
