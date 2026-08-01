import XCTest
@testable import StrictSwiftCore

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

    private let sharedBody = """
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

    private func wrappedFunction(name: String, body: String) -> String {
        """
        func \(name)() {
        \(body)
        }
        """
    }

    private func testConfiguration(compareAcrossModules: Bool = false) -> Configuration {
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
                            "excludeGenerated": .booleanValue(true),
                            "maxCandidatesPerRegion": .integerValue(32)
                        ]
                    )
                ]
            ),
            semanticMode: .off
        )
    }

    private func analyze(
        _ files: [SourceFile],
        configuration: Configuration
    ) async -> [Violation] {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationTests")
        let context = AnalysisContext(sourceFiles: files, workspace: root, configuration: configuration)
        guard let owner = context.canonicalSourceFile else { return [] }
        return await CodeDuplicationRule().analyze(owner, in: context)
    }
}
