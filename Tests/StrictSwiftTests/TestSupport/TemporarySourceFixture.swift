import Foundation
@testable import SwiftAssistCore

func makeTemporarySourceFixture(
    source: String,
    fileName: String = "test.swift"
) throws -> (directory: URL, sourceFile: SourceFile) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
        let fileURL = directory.appendingPathComponent(fileName)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        return (directory, try SourceFile(url: fileURL))
    } catch {
        try? FileManager.default.removeItem(at: directory)
        throw error
    }
}

func removeTemporarySourceFixture(at directory: URL) {
    let temporaryDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent(directory.lastPathComponent)
    guard directory.standardizedFileURL == temporaryDirectory.standardizedFileURL else { return }
    // best-effort: fixture teardown must not replace the test result
    try? FileManager.default.removeItem(at: temporaryDirectory)
}

func analyzeTemporarySource(
    with rule: any Rule,
    source: String,
    configuration: Configuration = .loadCritical(),
    fileName: String = "test.swift"
) async throws -> [Violation] {
    let (directory, sourceFile) = try makeTemporarySourceFixture(
        source: source,
        fileName: fileName
    )
    defer { removeTemporarySourceFixture(at: directory) }
    let context = AnalysisContext(configuration: configuration, projectRoot: directory)
    context.addSourceFile(sourceFile)
    return await rule.analyze(sourceFile, in: context)
}
