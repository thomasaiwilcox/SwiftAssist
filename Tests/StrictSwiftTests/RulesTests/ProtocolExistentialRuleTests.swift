import XCTest
@testable import SwiftAssistCore

final class ProtocolExistentialRuleTests: XCTestCase {
    func testColdExistentialBoundariesAbstainByDefault() async throws {
        let findings = try await analyze("""
        var stored: any Codable
        func process(_ value: any Codable) -> any Codable { value }
        typealias Erased = any Codable
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testReportsExistentialsAcrossAnnotatedHotPathSites() async throws {
        let findings = try await analyze("""
        @HotPath
        func process(_ value: any Codable) -> any Hashable {
            let local: any Equatable = 42
            return value as! any Hashable
        }
        """)

        XCTAssertEqual(findings.count, 3)
        XCTAssertEqual(
            Set(findings.compactMap { $0.supportingContext["siteKind"] }),
            ["binding", "parameter", "return"]
        )
        XCTAssertTrue(findings.allSatisfy {
            $0.supportingContext["hotPathEvidence"] == "annotation" &&
                $0.supportingContext["runtimeCostEvidence"] == "unmeasured" &&
                $0.structuredFixes.isEmpty
        })
    }

    func testHotPathInspectionIncludesNestedCollectionOptionalAndCompositionTypes() async throws {
        let findings = try await analyze("""
        @PerformanceCritical
        func process(
            _ values: [any Codable],
            fallback: (any Hashable)?,
            combined: any Codable & Sendable
        ) {}
        """)

        XCTAssertEqual(findings.count, 3)
        XCTAssertEqual(
            Set(findings.compactMap { $0.supportingContext["existentialConstraint"] }),
            ["Codable", "Hashable", "Codable & Sendable"]
        )
    }

    func testOpaqueAndConcreteTypesRemainOutOfScope() async throws {
        let findings = try await analyze("""
        @hotPath
        func makeView() -> some View {
            let title: String = "Hello"
            return Text(title)
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testIntentionalDispatchRationaleSuppressesAnnotatedBoundary() async throws {
        let findings = try await analyze("""
        // existential-dispatch: heterogeneous plugins are selected by runtime identifier.
        @HotPath
        func plugin(for id: String) -> any Plugin {
            registry[id]!
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRationaleRequiresExactMarkerAndNonemptyReason() async throws {
        let findings = try await analyze("""
        // Existential storage is intentional.
        @HotPath
        func first() -> any Plugin { plugin }

        // existential-dispatch:
        @HotPath
        func second() -> any Plugin { plugin }
        """)

        XCTAssertEqual(findings.count, 2)
    }

    func testDeferredAndNestedCallableBodiesDoNotInheritOuterHotPath() async throws {
        let findings = try await analyze("""
        @HotPath
        func outer() {
            let closure = {
                let value: any Codable = 42
                consume(value)
            }
            func nested(_ value: any Hashable) {
                consume(value)
            }
            consume(closure, nested)
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testBroadAuditModeReportsUnannotatedExistentials() async throws {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "protocol-existential": RuleSpecificConfiguration(
                        ruleId: "protocol-existential",
                        parameters: ["requireHotPathAnnotation": .booleanValue(false)]
                    ),
                ]
            )
        )

        let findings = try await analyze(
            "func process(_ value: any Codable) {}",
            configuration: configuration
        )

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(
            findings.first?.supportingContext["hotPathEvidence"],
            "configuration-disabled-requirement"
        )
    }

    func testUsesConfiguredSeverityAndHonorsDisabledConfiguration() async throws {
        let source = """
        @HotPath
        func process(_ value: any Codable) {}
        """
        let errorConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "protocol-existential": RuleSpecificConfiguration(
                        ruleId: "protocol-existential",
                        severity: .error
                    ),
                ]
            )
        )
        let disabledConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "protocol-existential": RuleSpecificConfiguration(
                        ruleId: "protocol-existential",
                        enabled: false
                    ),
                ]
            )
        )

        let configured = try await analyze(source, configuration: errorConfiguration)
        let disabled = try await analyze(source, configuration: disabledConfiguration)

        XCTAssertEqual(configured.map(\.severity), [.error])
        XCTAssertTrue(disabled.isEmpty)
    }

    func testDescriptorPublishesConservativeDefaultAndNoFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "protocol-existential")
        )
        let options = Dictionary(uniqueKeysWithValues: descriptor.options.map { ($0.name, $0) })

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertEqual(
            options["requireHotPathAnnotation"]?.defaultValue,
            .booleanValue(true)
        )
        XCTAssertFalse(descriptor.gateable)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration = Configuration()
    ) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: ProtocolExistentialRule(),
            source: source,
            configuration: configuration
        )
    }
}
