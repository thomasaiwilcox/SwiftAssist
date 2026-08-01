import XCTest
@testable import StrictSwiftCore

final class AnnotationScopeTrackerTests: XCTestCase {
    
    func testPerformanceCriticalAnnotation() async throws {
        let source = """
        @PerformanceCritical
        func processData() {
            let items = [1, 2, 3]
            for item in items {
                print(item)
            }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let tracker = AnnotationScopeTracker.analyze(sourceFile)
        
        // Check that the annotation is detected
        XCTAssertTrue(tracker.isInScope(annotation: .performanceCritical, file: fileURL, line: 2))
        XCTAssertTrue(tracker.isInScope(annotation: .performanceCritical, file: fileURL, line: 5))
        
        // Check that it's not in scope outside the function
        XCTAssertFalse(tracker.isInScope(annotation: .performanceCritical, file: fileURL, line: 8))
    }
    
    func testTestOnlyAnnotation() async throws {
        let source = """
        class DataManager {
            @TestOnly
            func clearCache() {
                // Implementation
            }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let tracker = AnnotationScopeTracker.analyze(sourceFile)
        
        // Check that TestOnly annotation is detected
        let testOnlyScopes = tracker.scopes(for: .testOnly)
        XCTAssertEqual(testOnlyScopes.count, 1)
        XCTAssertEqual(testOnlyScopes.first?.scopeType, .function)
        XCTAssertEqual(testOnlyScopes.first?.targetName, "clearCache")
    }
    
    func testMultipleAnnotations() async throws {
        let source = """
        @PerformanceCritical
        class FastProcessor {
            @HotPath
            func process() {
                // Hot path code
            }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let tracker = AnnotationScopeTracker.analyze(sourceFile)
        
        // Both annotations should be present
        XCTAssertGreaterThanOrEqual(tracker.scopes(for: .performanceCritical).count, 1)
        XCTAssertGreaterThanOrEqual(tracker.scopes(for: .hotPath).count, 1)
        
        // Function should be in both scopes (nested)
        let annotations = tracker.annotationsAt(file: fileURL, line: 4)
        XCTAssertTrue(annotations.contains(.performanceCritical))
        XCTAssertTrue(annotations.contains(.hotPath))
    }
    
    func testNoAnnotations() async throws {
        let source = """
        func regularFunction() {
            print("No annotations here")
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let tracker = AnnotationScopeTracker.analyze(sourceFile)
        
        // No annotations should be found
        XCTAssertEqual(tracker.scopes(for: .performanceCritical).count, 0)
        XCTAssertEqual(tracker.scopes(for: .testOnly).count, 0)
        XCTAssertEqual(tracker.annotationsAt(file: fileURL, line: 2).count, 0)
    }
    
    func testMultipleSourceFiles() async throws {
        let source1 = """
        @PerformanceCritical
        func fastFunction() {}
        """
        
        let source2 = """
        @TestOnly
        func testHelper() {}
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let file1URL = tempDir.appendingPathComponent("file1.swift")
        let file2URL = tempDir.appendingPathComponent("file2.swift")
        try source1.write(to: file1URL, atomically: true, encoding: .utf8)
        try source2.write(to: file2URL, atomically: true, encoding: .utf8)
        
        let sourceFile1 = try SourceFile(url: file1URL)
        let sourceFile2 = try SourceFile(url: file2URL)
        
        let tracker = AnnotationScopeTracker.analyze([sourceFile1, sourceFile2])
        
        // Should find annotations from both files
        XCTAssertEqual(tracker.scopes(for: .performanceCritical).count, 1)
        XCTAssertEqual(tracker.scopes(for: .testOnly).count, 1)
    }
}
