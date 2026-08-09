import XCTest
@testable import SwiftAssistCore

final class WeakDelegateRuleTests: XCTestCase {
    func testReportsStrongStoredDelegateAsOwnershipLead() async throws {
        let findings = try await analyze("""
        class ViewController {
            var delegate: SomeDelegate?
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.severity, .error)
        XCTAssertTrue(finding.message.contains("ownership direction and cycle risk require review"))
        XCTAssertEqual(finding.supportingContext["property"], "delegate")
        XCTAssertEqual(finding.supportingContext["referenceEvidence"], "unresolved-reference-semantics")
        XCTAssertEqual(finding.supportingContext["cycleEvidence"], "unproven")
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testDescriptorIsSyntaxAdvisoryWithoutFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "weak-delegate")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.requiredCapabilities, [.syntax])
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertFalse(descriptor.gateable)
    }

    func testAllowsWeakAndUnownedDelegateStorage() async throws {
        let findings = try await analyze("""
        class Coordinator {
            weak var delegate: SomeDelegate?
            unowned let parentDelegate: ParentDelegate
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotTreatLocalDelegateNamedValuesAsStoredProperties() async throws {
        let findings = try await analyze("""
        class Analyzer {
            func inspect() {
                let delegatePatterns: [String] = ["delegate", "dataSource"]
                let delegate: Handler? = nil
                _ = (delegatePatterns, delegate)
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotTreatClosureBindingsAsStoredProperties() async throws {
        let findings = try await analyze("""
        class Analyzer {
            let work = {
                let delegate: Handler? = nil
                return delegate
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRejectsGeneratedLookingNameSubstrings() async throws {
        let findings = try await analyze("""
        class Analyzer {
            let delegatePatterns: [String] = []
            let delegatedValue: String = ""
            let delegateQueue: [Int] = []
            let dataSourceConfiguration: String = ""
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testReportsDataSourceAndDelegateSuffixNames() async throws {
        let findings = try await analyze("""
        class Controller {
            var dataSource: TableDataSource?
            var navigationDelegate: NavigationDelegate?
        }
        """)

        XCTAssertEqual(findings.count, 2)
        XCTAssertEqual(Set(findings.compactMap { $0.supportingContext["property"] }), ["dataSource", "navigationDelegate"])
    }

    func testReportsDelegateLikeTypeWhenPropertyUsesAnotherName() async throws {
        let findings = try await analyze("""
        class Controller {
            var handler: NavigationDelegate?
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["nameEvidence"], "none")
        XCTAssertEqual(findings.first?.supportingContext["typeEvidence"], "NavigationDelegate")
    }

    func testClassBoundProtocolProvidesStrongerReferenceEvidence() async throws {
        let findings = try await analyze("""
        protocol NavigationDelegate: AnyObject {}

        class Controller {
            var delegate: (any NavigationDelegate)?
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["referenceEvidence"], "local-class-bound-protocol")
    }

    func testTransitiveClassBoundProtocolProvidesReferenceEvidence() async throws {
        let findings = try await analyze("""
        protocol ParentDelegate: AnyObject {}
        protocol ChildDelegate: ParentDelegate {}

        class Controller {
            var delegate: (any ChildDelegate)?
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["referenceEvidence"], "local-class-bound-protocol")
    }

    func testNonClassBoundProtocolAbstainsBecauseWeakWouldBeInvalid() async throws {
        let findings = try await analyze("""
        protocol NavigationDelegate {}

        class Controller {
            var delegate: (any NavigationDelegate)?
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testKnownValueTypeAbstainsEvenWhenPropertyIsNamedDelegate() async throws {
        let findings = try await analyze("""
        struct Handler {}

        class Controller {
            var delegate: Handler?
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testLocalReferenceTypeProvidesReferenceEvidence() async throws {
        let findings = try await analyze("""
        final class NavigationDelegate {}

        class Controller {
            let handler: NavigationDelegate
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["referenceEvidence"], "local-reference-type")
        XCTAssertTrue(findings.first?.structuredFixes.isEmpty == true)
    }

    func testSkipsInferredTypeBecauseReferenceSemanticsAreUnavailable() async throws {
        let findings = try await analyze("""
        class Controller {
            var delegate = makeHandler()
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testSkipsStaticComputedAndWrappedProperties() async throws {
        let findings = try await analyze("""
        @propertyWrapper
        struct Storage<Value> {
            var wrappedValue: Value
        }

        class Controller {
            static var delegate: SomeDelegate?
            var computedDelegate: SomeDelegate? { nil }
            @Storage var wrappedDelegate: SomeDelegate? = nil
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testStoredPropertyObserversRemainInScope() async throws {
        let findings = try await analyze("""
        class Controller {
            var delegate: SomeDelegate? {
                didSet { refresh() }
            }
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    func testNestedTypesDoNotCorruptOuterClassScope() async throws {
        let findings = try await analyze("""
        class Outer {
            struct Value {
                var delegate: SomeDelegate?
            }

            class Inner {
                var delegate: SomeDelegate?
            }

            var dataSource: SomeDataSource?
        }
        """)

        XCTAssertEqual(findings.count, 2)
        XCTAssertEqual(Set(findings.compactMap { $0.supportingContext["owner"] }), ["Outer", "Inner"])
    }

    func testStructAndEnumStorageRemainOutOfScope() async throws {
        let findings = try await analyze("""
        struct ValueOwner {
            var delegate: SomeDelegate?
        }

        enum Choice {
            case delegate(SomeDelegate)
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        try await analyzeTemporarySource(with: WeakDelegateRule(), source: source)
    }
}
