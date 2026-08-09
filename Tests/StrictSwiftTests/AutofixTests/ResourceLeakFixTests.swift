import Foundation
@testable import SwiftAssistCore
import XCTest

final class ResourceLeakFixTests: XCTestCase {
    func testDetectsUnclosedSwiftSystemFileDescriptor() async throws {
        let findings = try await analyze(
            """
            import SystemPackage

            func read(_ path: FilePath) throws {
                let descriptor = try FileDescriptor.open(path, .readOnly)
                _ = try descriptor.read(into: UnsafeMutableRawBufferPointer(start: nil, count: 0))
            }
            """
        )

        let finding = try XCTUnwrap(findings.only)
        XCTAssertEqual(finding.supportingContext["resourceKind"], "Swift System file descriptor")
        XCTAssertEqual(finding.supportingContext["acquisition"], "FileDescriptor.open")
        XCTAssertTrue(finding.message.contains("no visible cleanup or ownership transfer"))
        XCTAssertEqual(
            finding.structuredFixes.first?.edits.first?.newText,
            "\n    defer { try? descriptor.close() }"
        )
    }

    func testUsesConfiguredSeverity() async throws {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "resource-leak": RuleSpecificConfiguration(
                        ruleId: "resource-leak",
                        severity: .info
                    ),
                ]
            )
        )
        let findings = try await analyze(
            """
            import SystemPackage
            func open(_ path: FilePath) throws {
                let descriptor = try FileDescriptor.open(path, .readOnly)
                _ = descriptor.rawValue
            }
            """,
            configuration: configuration
        )

        XCTAssertEqual(findings.map(\.severity), [.info])
    }

    func testRecognizesDeferredDescriptorCleanup() async throws {
        let findings = try await analyze(
            """
            import SystemPackage
            func read(_ path: FilePath) throws {
                let descriptor = try FileDescriptor.open(path, .readOnly)
                defer { try? descriptor.close() }
                _ = descriptor.rawValue
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testRecognizesDirectDescriptorCleanup() async throws {
        let findings = try await analyze(
            """
            import SystemPackage
            func read(_ path: FilePath) throws {
                let descriptor = try FileDescriptor.open(path, .readOnly)
                do {
                    _ = descriptor.rawValue
                    try descriptor.close()
                } catch {
                    try? descriptor.close()
                    throw error
                }
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testReportsOpenedFoundationStream() async throws {
        let findings = try await analyze(
            """
            import Foundation
            func read(_ data: Data) {
                let stream = InputStream(data: data)
                stream.open()
                _ = stream.hasBytesAvailable
            }
            """
        )

        let finding = try XCTUnwrap(findings.only)
        XCTAssertEqual(finding.supportingContext["resourceKind"], "Foundation input stream")
        XCTAssertEqual(
            finding.structuredFixes.first?.edits.first?.newText,
            "\n    defer { stream.close() }"
        )
    }

    func testAbstainsForStreamThatWasNeverOpened() async throws {
        let findings = try await analyze(
            """
            import Foundation
            func make(_ data: Data) {
                let stream = InputStream(data: data)
                _ = stream.delegate
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testRecognizesStreamCleanup() async throws {
        let findings = try await analyze(
            """
            import Foundation
            func read(_ data: Data) {
                let stream = InputStream(data: data)
                stream.open()
                defer { stream.close() }
                _ = stream.hasBytesAvailable
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testReportsOpenedFoundationOutputStream() async throws {
        let findings = try await analyze(
            """
            import Foundation
            func write() {
                let stream = OutputStream.toMemory()
                stream.open()
                _ = stream.hasSpaceAvailable
            }
            """
        )

        let finding = try XCTUnwrap(findings.only)
        XCTAssertEqual(finding.supportingContext["resourceKind"], "Foundation output stream")
        XCTAssertEqual(
            finding.structuredFixes.first?.edits.first?.newText,
            "\n    defer { stream.close() }"
        )
    }

    func testAbstainsWhenOwnershipIsReturned() async throws {
        let findings = try await analyze(
            """
            import SystemPackage
            func open(_ path: FilePath) throws -> FileDescriptor {
                let descriptor = try FileDescriptor.open(path, .readOnly)
                return descriptor
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testAbstainsWhenOwnershipIsStored() async throws {
        let findings = try await analyze(
            """
            import SystemPackage
            final class Owner {
                var descriptor: FileDescriptor?

                func open(_ path: FilePath) throws {
                    let acquired = try FileDescriptor.open(path, .readOnly)
                    descriptor = acquired
                }
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotParseFixtureStringsAsLiveResourceAcquisition() async throws {
        let findings = try await analyze(
            #"""
            func fixture() {
                let source = """
                func example() throws {
                    let descriptor = try FileDescriptor.open(path, .readOnly)
                }
                """
                _ = source
            }
            """#
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotRequireExplicitCleanupForOwningFileHandleInitializer() async throws {
        let findings = try await analyze(
            """
            import Foundation
            func read(_ url: URL) throws {
                let handle = try FileHandle(forReadingFrom: url)
                _ = try handle.read(upToCount: 32)
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testRawFileDescriptorWrapperDoesNotProveOwnership() async throws {
        let findings = try await analyze(
            """
            import SystemPackage
            func wrap(_ rawValue: CInt) {
                let descriptor = FileDescriptor(rawValue: rawValue)
                _ = descriptor.rawValue
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testMatchingNamesWithoutProviderImportsDoNotProveResourceTypes() async throws {
        let findings = try await analyze(
            """
            struct FileDescriptor {
                static func open(_ path: String, _ mode: Int) -> Self { Self() }
            }
            struct InputStream {
                init(data: [UInt8]) {}
                func open() {}
            }

            func use() {
                let descriptor = FileDescriptor.open("path", 0)
                let stream = InputStream(data: [])
                stream.open()
                _ = descriptor
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testStructuredSuggestionRemainsReviewRequired() async throws {
        let source = """
        import SystemPackage
        func open(_ path: FilePath) throws {
            let descriptor = try FileDescriptor.open(path, .readOnly)
            _ = descriptor.rawValue
        }
        """
        let findings = try await analyze(source)
        let finding = try XCTUnwrap(findings.only)
        let fix = try XCTUnwrap(finding.structuredFixes.only)

        XCTAssertEqual(fix.safety, .reviewRequired)
        XCTAssertFalse(finding.hasAutoFix)

        do {
            _ = try await FixApplier().apply(fix: fix, to: source)
            XCTFail("Expected review-required fix to be rejected")
        } catch FixError.notAllowlisted(let ruleID) {
            XCTAssertEqual(ruleID, "resource-leak")
        }
    }

    func testDescriptorRemainsSyntaxAdvisory() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "resource-leak")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.requiredCapabilities, [.syntax])
        XCTAssertEqual(descriptor.fixPolicy, .reviewOnly)
        XCTAssertFalse(descriptor.gateable)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration = .loadCritical()
    ) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: ResourceLeakRule(),
            source: source,
            configuration: configuration,
            fileName: "ResourceLeakFixture.swift"
        )
    }
}

private extension Array {
    var only: Element? {
        count == 1 ? self[0] : nil
    }
}
