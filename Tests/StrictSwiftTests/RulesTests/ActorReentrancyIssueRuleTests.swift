import XCTest
@testable import SwiftAssistCore

final class ActorReentrancyIssueRuleTests: XCTestCase {
    func testReportsBranchCompatibleMutationSuspensionAndAccess() async throws {
        let findings = try await analyze("""
        actor Counter {
            var value = 0

            func increment() async {
                value += 1
                await persist()
                print(value)
            }

            func persist() async {}
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertTrue(finding.message.contains("branch-compatible await"))
        XCTAssertEqual(finding.supportingContext["property"], "value")
        XCTAssertEqual(finding.supportingContext["flowEvidence"], "lexically-ordered, branch-compatible")
        XCTAssertEqual(finding.supportingContext["transformationRecipe"], "harden-actor-reentrancy@1")
        XCTAssertEqual(finding.relatedLocations.count, 2)
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testDescriptorIsSyntaxAdvisoryWithoutGenericFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "actor-reentrancy-issue")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.requiredCapabilities, [.syntax])
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertFalse(descriptor.gateable)
    }

    func testDoesNotReportWithoutPostSuspensionAccess() async throws {
        let findings = try await analyze("""
        actor Counter {
            var value = 0

            func increment() async {
                value += 1
                await persist()
            }

            func persist() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotConfuseLocalBindingWithActorState() async throws {
        let findings = try await analyze("""
        actor Counter {
            var value = 0

            func format() async {
                var value = 1
                value += 1
                await persist()
                print(value)
            }

            func persist() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotReportClasses() async throws {
        let findings = try await analyze("""
        final class Counter {
            var value = 0

            func increment() async {
                value += 1
                await persist()
                print(value)
            }

            func persist() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotAnalyzeNestedClassMethodAsActorMember() async throws {
        let findings = try await analyze("""
        actor Owner {
            var value = 0

            final class Worker {
                var value = 0
                func run() async {
                    value += 1
                    await Task.yield()
                    print(value)
                }
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotTreatStaticOrNonisolatedStateAsActorIsolated() async throws {
        let findings = try await analyze("""
        actor Owner {
            nonisolated(unsafe) static var shared = 0
            nonisolated(unsafe) var externallySynchronized = 0

            nonisolated func update() async {
                Self.shared += 1
                externallySynchronized += 1
                await Task.yield()
                print(Self.shared, externallySynchronized)
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testGuardExitMutationCannotFlowToLaterAwait() async throws {
        let findings = try await analyze("""
        actor Session {
            var state = 0

            func unlock(enabled: Bool) async {
                guard enabled else {
                    state = -1
                    return
                }
                await authenticate()
                print(state)
            }

            func authenticate() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testTerminatingIfMutationCannotFlowToLaterAwait() async throws {
        let findings = try await analyze("""
        actor Client {
            var isInitialized = false

            func ensureInitialized(usingInjectedExecutor: Bool) async {
                if usingInjectedExecutor {
                    isInitialized = true
                    return
                }
                await initializeService()
                print(isInitialized)
            }

            func initializeService() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testNonterminatingIfMutationCanFlowToLaterAwait() async throws {
        let findings = try await analyze("""
        actor Session {
            var state = 0

            func refresh(enabled: Bool) async {
                if enabled {
                    state = 1
                }
                await fetch()
                print(state)
            }

            func fetch() async {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    func testMutuallyExclusiveIfBranchesDoNotFormAPath() async throws {
        let findings = try await analyze("""
        actor Session {
            var state = 0

            func refresh(enabled: Bool) async {
                if enabled {
                    state = 1
                } else {
                    await fetch()
                    print(state)
                }
            }

            func fetch() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testEventsWithinSameBranchRemainReportable() async throws {
        let findings = try await analyze("""
        actor Session {
            var state = 0

            func refresh(enabled: Bool) async {
                if enabled {
                    state = 1
                    await fetch()
                    print(state)
                }
            }

            func fetch() async {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    func testAccessInsideAwaitExpressionIsNotPostSuspensionEvidence() async throws {
        let findings = try await analyze("""
        actor Session {
            var state = 0

            func refresh() async {
                state = 1
                await fetch(expected: state)
            }

            func fetch(expected: Int) async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testMutationAfterEarlierAwaitDoesNotMoveBeforeLaterAwait() async throws {
        let findings = try await analyze("""
        actor Resolver {
            var degradationReason: String?

            func resolve() async {
                for _ in 0..<2 {
                    await query()
                    degradationReason = "unavailable"
                }
                if degradationReason == nil {
                    await fallback()
                }
            }

            func query() async {}
            func fallback() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testReportsKnownCollectionMutation() async throws {
        let findings = try await analyze("""
        actor Queue {
            var items: [Int] = []

            func enqueue() async {
                items.append(1)
                await persist()
                print(items.count)
            }

            func persist() async {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["property"], "items")
    }

    func testReportsSubscriptMutation() async throws {
        let findings = try await analyze("""
        actor Cache {
            var values = ["key": 0]

            func update() async {
                values["key"] = 1
                await persist()
                print(values["key"] as Any)
            }

            func persist() async {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["property"], "values")
    }

    func testAnalyzesSameFileActorExtensions() async throws {
        let findings = try await analyze("""
        actor Queue {
            var items: [Int] = []
        }

        extension Queue {
            func enqueue() async {
                items.append(1)
                await persist()
                print(items.count)
            }

            func persist() async {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    func testMutuallyExclusiveSwitchCasesDoNotFormAPath() async throws {
        let findings = try await analyze("""
        actor Session {
            var state = 0

            func refresh(mode: Int) async {
                switch mode {
                case 0:
                    state = 1
                default:
                    await fetch()
                    print(state)
                }
            }

            func fetch() async {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        try await analyzeTemporarySource(with: ActorReentrancyIssueRule(), source: source)
    }
}
