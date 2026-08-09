import XCTest
@testable import SwiftAssistCore

final class IncrementalAnalysisTests: XCTestCase {

    // MARK: - FileFingerprint Tests

    func testFileFingerprintHashConsistency() {
        let content = "let x = 1"
        let fingerprint1 = FileFingerprint(path: "/test.swift", content: content)
        let fingerprint2 = FileFingerprint(path: "/test.swift", content: content)

        XCTAssertEqual(fingerprint1, fingerprint2)
        XCTAssertEqual(fingerprint1.modificationDate, .distantPast)
    }

    func testFileFingerprintHashDifference() {
        let fingerprint1 = FileFingerprint(path: "/test.swift", content: "let x = 1")
        let fingerprint2 = FileFingerprint(path: "/test.swift", content: "let x = 2")

        XCTAssertNotEqual(fingerprint1.contentHash, fingerprint2.contentHash)
    }

    func testFileFingerprintFNV1a() {
        // Test known FNV-1a hash values
        let hash1 = FileFingerprint.fnv1aHash("hello")
        let hash2 = FileFingerprint.fnv1aHash("hello")
        let hash3 = FileFingerprint.fnv1aHash("world")

        XCTAssertEqual(hash1, hash2, "Same input should produce same hash")
        XCTAssertNotEqual(hash1, hash3, "Different input should produce different hash")
    }

    func testFileFingerprintEquality() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let fp1 = FileFingerprint(path: "/test.swift", contentHash: 12345, modificationDate: date, size: 100)
        let fp2 = FileFingerprint(path: "/test.swift", contentHash: 12345, modificationDate: date, size: 100)
        let fp3 = FileFingerprint(path: "/other.swift", contentHash: 12345, modificationDate: date, size: 100)

        XCTAssertEqual(fp1, fp2)
        XCTAssertNotEqual(fp1, fp3)
    }

    // MARK: - CachedFileResult Tests

    func testCachedFileResultCreation() {
        let fingerprint = FileFingerprint(path: "/test.swift", content: "let x = 1")
        let violations: [Violation] = []

        let result = CachedFileResult(fingerprint: fingerprint, violations: violations, analyzerVersion: "0.9.0")

        XCTAssertEqual(result.fingerprint, fingerprint)
        XCTAssertEqual(result.violations.count, 0)
        XCTAssertEqual(result.analyzerVersion, "0.9.0")
    }

    // MARK: - CacheMetadata Tests

    func testCacheMetadataValidity() {
        let configHash: UInt64 = 12345
        let metadata = CacheMetadata(configurationHash: configHash)

        XCTAssertTrue(metadata.isValid(for: configHash))
        XCTAssertFalse(metadata.isValid(for: 54321))
    }

    // MARK: - AnalysisCache Tests

    func testAnalysisCacheCreation() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = Configuration.default

        let cache = AnalysisCache(projectRoot: tempDir, configuration: config, enabled: true)

        let stats = await cache.statistics
        XCTAssertEqual(stats.cachedFileCount, 0)
        XCTAssertTrue(stats.isEnabled)
    }

    func testAnalysisCacheDisabled() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = Configuration.default

        let cache = AnalysisCache(projectRoot: tempDir, configuration: config, enabled: false)

        let stats = await cache.statistics
        XCTAssertFalse(stats.isEnabled)
    }

    func testAnalysisCacheIdentityIncludesAnalyzerImplementation() async {
        let root = URL(fileURLWithPath: "/tmp/SwiftAssistImplementationCache")
        let first = AnalysisCache(
            projectRoot: root,
            configuration: .default,
            analysisImplementationFingerprint: "executable-sha256:first"
        )
        let second = AnalysisCache(
            projectRoot: root,
            configuration: .default,
            analysisImplementationFingerprint: "executable-sha256:second"
        )

        let firstHash = await first.statistics.configurationHash
        let secondHash = await second.statistics.configurationHash

        XCTAssertNotEqual(firstHash, secondHash)
    }

    func testChangedAnalyzerImplementationInvalidatesPersistedResults() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-implementation-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceURL = root.appendingPathComponent("Subject.swift")
        try "let value = 1\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        let oldCache = AnalysisCache(
            projectRoot: root,
            configuration: .default,
            analysisImplementationFingerprint: "executable-sha256:old"
        )
        await oldCache.cacheResult(
            for: sourceURL,
            violations: [
                Violation(
                    ruleId: "file-length",
                    category: .complexity,
                    severity: .warning,
                    message: "stale result",
                    location: Location(file: sourceURL, line: 1, column: 1)
                )
            ]
        )
        try await oldCache.save()

        let sameCache = AnalysisCache(
            projectRoot: root,
            configuration: .default,
            analysisImplementationFingerprint: "executable-sha256:old"
        )
        try await sameCache.load()
        let preservedResult = await sameCache.getCachedResult(for: sourceURL)
        XCTAssertEqual(preservedResult?.violations.first?.message, "stale result")

        let newCache = AnalysisCache(
            projectRoot: root,
            configuration: .default,
            analysisImplementationFingerprint: "executable-sha256:new"
        )
        try await newCache.load()

        let cachedResult = await newCache.getCachedResult(for: sourceURL)
        XCTAssertNil(cachedResult)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(AnalysisCache.defaultCacheDirectoryName).path
            )
        )
    }

    func testAnalysisCacheIdentityIncludesExternalSemanticBuildMetadata() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cache-\(UUID().uuidString)", isDirectory: true)
        let buildPath = root.appendingPathComponent("external-build", isDirectory: true)
        let description = buildPath
            .appendingPathComponent("arm64-apple-macosx/debug", isDirectory: true)
            .appendingPathComponent("description.json")
        try FileManager.default.createDirectory(
            at: description.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let configuration = Configuration(semanticBuildPath: buildPath.path)
        try buildDescription(moduleName: "Before").write(to: description)
        let first = await AnalysisCache(
            projectRoot: root,
            configuration: configuration
        ).statistics.configurationHash

        try buildDescription(moduleName: "After").write(to: description)
        let second = await AnalysisCache(
            projectRoot: root,
            configuration: configuration
        ).statistics.configurationHash

        XCTAssertNotEqual(first, second)
    }

    private func buildDescription(moduleName: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "swiftCommands": [
                "App": [
                    "moduleName": moduleName,
                    "otherArguments": [],
                    "sources": ["/tmp/App.swift"]
                ]
            ]
        ])
    }

    // MARK: - Configuration Discovery Tests

    func testConfigurationDiscoveryNoConfig() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let discovered = Configuration.discover(in: tempDir)
        XCTAssertNil(discovered)
    }

    func testConfigurationDiscoveryFindsHiddenYml() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create .strictswift.yml
        let configPath = tempDir.appendingPathComponent(".strictswift.yml")
        try "profile: critical".write(to: configPath, atomically: true, encoding: .utf8)

        let discovered = Configuration.discover(in: tempDir)
        XCTAssertNotNil(discovered)
        XCTAssertEqual(discovered?.lastPathComponent, ".strictswift.yml")
    }

    func testConfigurationDiscoveryFindsYaml() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create strictswift.yaml (not hidden)
        let configPath = tempDir.appendingPathComponent("strictswift.yaml")
        try "profile: critical".write(to: configPath, atomically: true, encoding: .utf8)

        let discovered = Configuration.discover(in: tempDir)
        XCTAssertNotNil(discovered)
        XCTAssertEqual(discovered?.lastPathComponent, "strictswift.yaml")
    }

    func testConfigurationDiscoveryPriority() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create both hidden and non-hidden configs
        let hiddenConfig = tempDir.appendingPathComponent(".strictswift.yml")
        let visibleConfig = tempDir.appendingPathComponent("strictswift.yml")

        try "profile: critical".write(to: hiddenConfig, atomically: true, encoding: .utf8)
        try "profile: strict".write(to: visibleConfig, atomically: true, encoding: .utf8)

        // Hidden config should take priority
        let discovered = Configuration.discover(in: tempDir)
        XCTAssertNotNil(discovered)
        XCTAssertEqual(discovered?.lastPathComponent, ".strictswift.yml")
    }

    // MARK: - SourceFile Fingerprinting Tests

    func testSourceFileFingerprintGeneration() {
        let url = URL(fileURLWithPath: "/tmp/test.swift")
        let source = "let x = 1"

        let sourceFile = SourceFile(url: url, source: source)
        let fingerprint = sourceFile.fingerprint

        XCTAssertEqual(fingerprint.path, "/tmp/test.swift")
        XCTAssertEqual(fingerprint.size, Int64(source.utf8.count))
        XCTAssertEqual(fingerprint.contentHash, FileFingerprint.fnv1aHash(source))
    }

    func testDiskSourceFileFingerprintMatchesFilesystemFingerprint() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("Unicode.swift")
        let source = "let café = 1\n"
        try source.write(to: url, atomically: true, encoding: .utf8)
        let modificationDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: modificationDate],
            ofItemAtPath: url.path
        )

        let sourceFile = try SourceFile(url: url)

        XCTAssertEqual(sourceFile.source(), source)
        XCTAssertEqual(sourceFile.fingerprint, try FileFingerprint(url: url))
        XCTAssertEqual(sourceFile.fileSize, Int64(source.utf8.count))
        XCTAssertEqual(
            sourceFile.modificationDate.timeIntervalSince1970,
            modificationDate.timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    func testSourceFileContentHashConsistency() {
        let url = URL(fileURLWithPath: "/tmp/test.swift")
        let source = "struct MyStruct { var value: Int }"

        let sourceFile1 = SourceFile(url: url, source: source)
        let sourceFile2 = SourceFile(url: url, source: source)

        XCTAssertEqual(sourceFile1.contentHash, sourceFile2.contentHash)
        XCTAssertEqual(sourceFile1.fingerprint, sourceFile2.fingerprint)
        XCTAssertEqual(sourceFile1.modificationDate, .distantPast)
    }

    // MARK: - IncrementalAnalysisResult Tests

    func testIncrementalAnalysisResultStatistics() {
        let result = IncrementalAnalysisResult(
            violations: [],
            cachedFileCount: 8,
            analyzedFileCount: 2,
            cacheHitRate: 0.8
        )

        XCTAssertEqual(result.totalFileCount, 10)
        XCTAssertEqual(result.cachedFileCount, 8)
        XCTAssertEqual(result.analyzedFileCount, 2)
        XCTAssertEqual(result.cacheHitRate, 0.8, accuracy: 0.001)
    }

    func testIncrementalAnalysisResultWithViolations() {
        let location = Location(file: URL(fileURLWithPath: "/test.swift"), line: 1, column: 1)
        let violation = Violation(
            ruleId: "test-rule",
            category: .safety,
            severity: .warning,
            message: "Test violation",
            location: location
        )

        let result = IncrementalAnalysisResult(
            violations: [violation],
            cachedFileCount: 5,
            analyzedFileCount: 5,
            cacheHitRate: 0.5
        )

        XCTAssertEqual(result.violations.count, 1)
        XCTAssertEqual(result.violations.first?.ruleId, "test-rule")
    }

    // MARK: - Analyzer Incremental Init Tests

    func testAnalyzerWithCache() async {
        let config = Configuration.default
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = AnalysisCache(projectRoot: tempDir, configuration: config)

        let analyzer = Analyzer(configuration: config, cache: cache)

        // Analyzer should be created successfully with cache
        XCTAssertNotNil(analyzer)
    }

    func testAnalyzerWithoutCache() async throws {
        let config = Configuration.default
        let analyzer = Analyzer(configuration: config)

        // Should work without cache (falls back to regular analysis)
        XCTAssertNotNil(analyzer)
    }
}
