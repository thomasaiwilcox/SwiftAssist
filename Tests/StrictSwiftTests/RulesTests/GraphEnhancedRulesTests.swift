import XCTest
@testable import SwiftAssistCore

/// Tests for graph-enhanced rules
final class GraphEnhancedRulesTests: XCTestCase {
    
    // MARK: - CouplingMetricsRule Tests
    
    func testCouplingMetricsRuleMetadata() {
        let rule = CouplingMetricsRule()
        XCTAssertEqual(rule.id, "coupling-metrics")
        XCTAssertEqual(rule.category, .architecture)
        XCTAssertFalse(rule.enabledByDefault)
    }
    
    func testCouplingMetricsRuleDisabledWithoutConfig() async throws {
        let rule = CouplingMetricsRule()
        
        let source = """
        class TestClass {
            func doSomething() {}
        }
        """
        
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/test/TestClass.swift"),
            source: source,
            moduleName: "TestModule"
        )
        
        let config = Configuration() // useEnhancedRules defaults to false
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/test"),
            configuration: config
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        XCTAssertTrue(violations.isEmpty)
    }

    func testCouplingMetricsIgnoreAmbiguousConservativeReferenceFanout() async throws {
        let noise = (0..<20).map { index in
            "struct Noise\(index) { let identifier: String }"
        }.joined(separator: "\n")
        let source = """
        \(noise)

        enum TinyError: Error {
            case invalid(String)

            var message: String {
                switch self {
                case .invalid(let identifier): identifier
                }
            }
        }
        """
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/test/Coupling.swift"),
            source: source,
            moduleName: "TestModule"
        )
        var configuration = Configuration(useEnhancedRules: true)
        configuration.setRuleParameter("coupling-metrics", "maxAfferentCoupling", value: 100)
        configuration.setRuleParameter("coupling-metrics", "maxEfferentCoupling", value: 2)
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/test"),
            configuration: configuration
        )

        let violations = await CouplingMetricsRule().analyze(sourceFile, in: context)

        XCTAssertFalse(violations.contains { $0.matchedConstruct == "enum TinyError" })
    }

    func testCouplingMetricsRollMemberDependenciesUpToOwningType() async throws {
        let source = """
        struct FirstDependency {}
        struct SecondDependency {}

        struct Consumer {
            func consume(_ first: FirstDependency, _ second: SecondDependency) {
                _ = first
                _ = second
            }
        }
        """
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/test/Consumer.swift"),
            source: source,
            moduleName: "TestModule"
        )
        var configuration = Configuration(useEnhancedRules: true)
        configuration.setRuleParameter("coupling-metrics", "maxAfferentCoupling", value: 100)
        configuration.setRuleParameter("coupling-metrics", "maxEfferentCoupling", value: 1)
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/test"),
            configuration: configuration
        )

        let violation = await CouplingMetricsRule().analyze(sourceFile, in: context).first {
            $0.matchedConstruct == "struct Consumer"
        }

        XCTAssertEqual(violation?.supportingContext["efferentCoupling"], "2")
    }

    func testCouplingMetricsIgnoreUniquelyNamedBareMemberReferences() async throws {
        let source = """
        struct SharedState {
            let token: String
        }

        struct FirstConsumer {
            func consume(token: String) -> String { token }
        }

        struct SecondConsumer {
            func consume(token: String) -> String { token }
        }
        """
        let sourceWithUnrelatedDuplicate = source + """

        struct UnrelatedState {
            let token: String
        }
        """

        for (name, candidate) in [
            ("unique", source),
            ("duplicate", sourceWithUnrelatedDuplicate),
        ] {
            let sourceFile = SourceFile(
                url: URL(fileURLWithPath: "/test/\(name).swift"),
                source: candidate,
                moduleName: "TestModule"
            )
            var configuration = Configuration(useEnhancedRules: true)
            configuration.setRuleParameter("coupling-metrics", "maxAfferentCoupling", value: 0)
            configuration.setRuleParameter("coupling-metrics", "maxEfferentCoupling", value: 100)
            let context = AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/test"),
                configuration: configuration
            )

            let violations = await CouplingMetricsRule().analyze(sourceFile, in: context)

            XCTAssertFalse(
                violations.contains { $0.matchedConstruct == "struct SharedState" },
                "bare identifiers must not become coupling evidence in the \(name) case"
            )
        }
    }

    func testCouplingMetricsCountDirectTypeReferencesAsAfferentCoupling() async throws {
        let source = """
        struct SharedState {}

        struct Consumer {
            let state: SharedState
        }
        """
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/test/DirectTypeReference.swift"),
            source: source,
            moduleName: "TestModule"
        )
        var configuration = Configuration(useEnhancedRules: true)
        configuration.setRuleParameter("coupling-metrics", "maxAfferentCoupling", value: 0)
        configuration.setRuleParameter("coupling-metrics", "maxEfferentCoupling", value: 100)
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/test"),
            configuration: configuration
        )

        let violation = await CouplingMetricsRule().analyze(sourceFile, in: context).first {
            $0.matchedConstruct == "struct SharedState"
        }

        XCTAssertEqual(violation?.supportingContext["afferentCoupling"], "1")
    }
    
    // MARK: - CircularDependencyGraphRule Tests
    
    func testCircularDependencyGraphRuleMetadata() {
        let rule = CircularDependencyGraphRule()
        XCTAssertEqual(rule.id, "circular-dependency")
        XCTAssertEqual(rule.category, .architecture)
        XCTAssertEqual(rule.defaultSeverity, .error)
        XCTAssertFalse(rule.enabledByDefault)
    }
}
