import XCTest
@testable import SwiftAssistCore

final class UnsafeDocumentationRuleTests: XCTestCase {
    
    private var rule: UnsafeDocumentationRule!
    
    override func setUp() {
        super.setUp()
        rule = UnsafeDocumentationRule()
    }
    
    // MARK: - Test Helpers
    
    private func analyze(_ source: String) async throws -> [Violation] {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        return await rule.analyze(sourceFile, in: context)
    }
    
    // MARK: - Force Unwrap Tests
    
    func testDetectsForceUnwrapWithoutComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            let result = value!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("value!") ?? false)
        XCTAssertTrue(violations.first?.message.contains("SAFETY") ?? false)
    }
    
    func testAllowsForceUnwrapWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY: value is guaranteed to be non-nil by initialization
            let result = value!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Force Try Tests
    
    func testDetectsForceTryWithoutComment() async throws {
        let source = """
        func example() throws {
            try! dangerousOperation()
        }
        
        func dangerousOperation() throws {
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("try!") ?? false)
    }
    
    func testAllowsForceTryWithSafetyComment() async throws {
        let source = """
        func example() throws {
            // SAFETY: This operation is known to never fail in this context
            try! dangerousOperation()
        }
        
        func dangerousOperation() throws {
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Force Cast Tests
    
    func testDetectsForceCastWithoutComment() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            let result = value as! String
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("as!") ?? false)
    }
    
    func testAllowsForceCastWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            // SAFETY: value is guaranteed to be a String by construction
            let result = value as! String
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Unsafely Unwrapped Tests
    
    func testDetectsUnsafelyUnwrappedWithoutComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            let result = value.unsafelyUnwrapped
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("unsafelyUnwrapped") ?? false)
    }
    
    func testAllowsUnsafelyUnwrappedWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY: value is guaranteed non-nil by prior check
            let result = value.unsafelyUnwrapped
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Unsafe Bit Cast Tests
    
    func testDetectsUnsafeBitCastWithoutComment() async throws {
        let source = """
        func example() {
            let value: Int = 42
            let result = unsafeBitCast(value, to: UInt.self)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("unsafeBitCast") ?? false)
    }
    
    func testAllowsUnsafeBitCastWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Int = 42
            // SAFETY: Int and UInt have the same memory layout
            let result = unsafeBitCast(value, to: UInt.self)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Case Sensitivity Tests
    
    func testSafetyCommentIsCaseInsensitive() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // safety: lowercase works too
            let result = value!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    func testSafetyCommentWithDifferentCasing() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // Safety: Mixed case works
            let result = value!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }

    func testSafetyCommentRequiresAnExplanation() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY:
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
    }
    
    // MARK: - Comment Position Tests
    
    func testSafetyCommentMustBePrecedingLine() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            let result = value! // SAFETY: same line doesn't count
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1, "Comment on same line should not be accepted")
    }
    
    func testSafetyCommentTooFarAway() async throws {
        let source = """
        func example() {
            // SAFETY: This comment is too far
            let value: Int? = 42
            let result = value!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1, "Comment not immediately before should not be accepted")
    }

    func testSafetyCommentSeparatedByBlankLineDoesNotCount() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY: value was initialized above

            let result = value!
        }
        """

        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
    }
    
    // MARK: - Multiple Operations Tests
    
    func testMultipleUnsafeOpsEachNeedComment() async throws {
        let source = """
        func example() {
            let a: Int? = 1
            let b: Int? = 2
            let c: Int? = 3
            
            // SAFETY: a is guaranteed non-nil
            let x = a!
            let y = b!
            let z = c!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 2, "Should have violations for b! and c!")
        XCTAssertTrue(violations.contains(where: { $0.message.contains("b!") }))
        XCTAssertTrue(violations.contains(where: { $0.message.contains("c!") }))
    }
    
    func testEachOperationCanHaveItsOwnComment() async throws {
        let source = """
        func example() {
            let a: Int? = 1
            let b: Int? = 2
            let c: Int? = 3
            
            // SAFETY: a is guaranteed non-nil
            let x = a!
            // SAFETY: b is guaranteed non-nil
            let y = b!
            // SAFETY: c is guaranteed non-nil
            let z = c!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Unsafe Pointer Tests
    
    func testDetectsUnsafePointerWithoutComment() async throws {
        let source = """
        func example() {
            let ptr = UnsafePointer<Int>.allocate(capacity: 1)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("UnsafePointer") ?? false)
    }
    
    func testDetectsUnsafeMutablePointerWithoutComment() async throws {
        let source = """
        func example() {
            let ptr = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("UnsafeMutablePointer") ?? false)
    }
    
    func testAllowsUnsafePointerWithSafetyComment() async throws {
        let source = """
        func example() {
            // SAFETY: Pointer is deallocated properly after use
            let ptr = UnsafePointer<Int>.allocate(capacity: 1)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }

    func testDoesNotMatchUserDefinedNameContainingUnsafePointerSpelling() async throws {
        let source = """
        func MyUnsafePointerFactory() -> Int { 1 }
        let value = MyUnsafePointerFactory()
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }
    
    // MARK: - Block Comment Tests
    
    func testRequiresExactLineSafetyCommentRatherThanBlockComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            /* SAFETY: value is guaranteed non-nil by initialization */
            let result = value!
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
    }
    
    // MARK: - Mixed Unsafe Operations Tests
    
    func testDetectsMixedUnsafeOperations() async throws {
        let source = """
        func example() {
            let opt: Int? = 42
            let any: Any = "hello"
            
            let a = opt!
            let b = any as! String
            try! dangerousOperation()
        }
        
        func dangerousOperation() throws {
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 3, "Should detect force unwrap, force cast, and force try")
    }
    
    func testDoesNotFlagSafeOptionalHandling() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            
            // Safe optional handling - should not trigger violations
            if let unwrapped = value {
                print(unwrapped)
            }
            
            guard let unwrapped = value else { return }
            
            let result = value ?? 0
            
            let optional = value?.description
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    func testDoesNotFlagRegularTry() async throws {
        let source = """
        func example() {
            do {
                try dangerousOperation()
            } catch {
                print(error)
            }
            
            let result = try? dangerousOperation()
        }
        
        func dangerousOperation() throws {
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    func testDoesNotFlagConditionalCast() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            
            // Safe casting - should not trigger violations
            if let string = value as? String {
                print(string)
            }
            
            guard let string = value as? String else { return }
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 0)
    }
}
