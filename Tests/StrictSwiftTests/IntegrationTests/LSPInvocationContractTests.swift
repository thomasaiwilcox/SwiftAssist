import Foundation
import XCTest
@testable import SwiftAssistCore

final class LSPInvocationContractTests: XCTestCase {
    func testVersionExitsWithoutReadingOpenStandardInput() throws {
        for executableName in ["swiftassist-lsp", "strictswift-lsp"] {
            let result = try runLSP(executableName: executableName, arguments: ["--version"])

            XCTAssertEqual(result.status, 0, result.stderr)
            XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), SwiftAssistVersion.current)
            XCTAssertTrue(result.stderr.isEmpty)
        }
    }

    func testHelpUsesInvokedProductNameAndExitsWithOpenStandardInput() throws {
        for executableName in ["swiftassist-lsp", "strictswift-lsp"] {
            let result = try runLSP(executableName: executableName, arguments: ["--help"])

            XCTAssertEqual(result.status, 0, result.stderr)
            XCTAssertTrue(result.stdout.contains("USAGE: \(executableName)"))
            XCTAssertTrue(result.stdout.contains("--version"))
            XCTAssertTrue(result.stderr.isEmpty)
        }
    }

    func testUnknownArgumentFailsWithoutStartingServer() throws {
        let result = try runLSP(arguments: ["--definitely-unknown"])

        XCTAssertEqual(result.status, 64)
        XCTAssertTrue(result.stdout.isEmpty)
        XCTAssertTrue(result.stderr.contains("Unknown argument: --definitely-unknown"))
        XCTAssertTrue(result.stderr.contains("USAGE: swiftassist-lsp"))
        XCTAssertFalse(result.stderr.contains("LSP Server starting"))
    }

    func testEndOfInputStopsServerWithoutShutdownHandshake() throws {
        let result = try runLSP(arguments: [], closeInput: true)

        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertTrue(result.stdout.isEmpty)
        XCTAssertTrue(result.stderr.contains("SwiftAssist LSP Server starting"))
        XCTAssertTrue(result.stderr.contains("Input stream closed"))
        XCTAssertTrue(result.stderr.contains("SwiftAssist LSP Server stopped"))
    }

    func testInvalidContentLengthsTerminateWithoutTrappingOrWaitingForInput() throws {
        let negative = try runLSP(
            arguments: [],
            input: Data("Content-Length: -1\r\n\r\n".utf8),
            closeInput: true
        )
        XCTAssertEqual(negative.status, 0, negative.stderr)
        XCTAssertTrue(negative.stderr.contains("invalidContentLength"))

        let oversized = try runLSP(
            arguments: [],
            input: Data("Content-Length: 67108865\r\n\r\n".utf8),
            closeInput: true
        )
        XCTAssertEqual(oversized.status, 0, oversized.stderr)
        XCTAssertTrue(oversized.stderr.contains("messageTooLarge"))
    }

    func testOversizedHeaderTerminatesBeforeAccumulatingMoreInput() throws {
        let result = try runLSP(
            arguments: [],
            input: Data(repeating: UInt8(ascii: "a"), count: 8_193),
            closeInput: true
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertTrue(result.stderr.contains("headerTooLarge"))
    }

    func testHeaderNamesAreCaseInsensitiveAndDuplicatesAreRejected() throws {
        let exitBody = Data(#"{"jsonrpc":"2.0","method":"exit"}"#.utf8)
        let lowercase = try runLSP(
            arguments: [],
            input: framed(exitBody, headerName: "content-length"),
            closeInput: true
        )
        XCTAssertEqual(lowercase.status, 0, lowercase.stderr)
        XCTAssertTrue(lowercase.stderr.contains("Exit notification received"))

        var duplicateFrame = Data("Content-Length: \(exitBody.count)\r\n".utf8)
        duplicateFrame.append(Data("content-length: \(exitBody.count)\r\n\r\n".utf8))
        duplicateFrame.append(exitBody)
        let duplicate = try runLSP(
            arguments: [],
            input: duplicateFrame,
            closeInput: true
        )
        XCTAssertEqual(duplicate.status, 0, duplicate.stderr)
        XCTAssertTrue(duplicate.stderr.contains("duplicateHeader"))
    }

    func testOutOfRangeProtocolNumbersNeverTrap() throws {
        let hugeID = Data(#"{"jsonrpc":"2.0","id":1e300,"method":"shutdown"}"#.utf8)
        let idResult = try runLSP(
            arguments: [],
            input: framed(hugeID),
            closeInput: true
        )
        XCTAssertEqual(idResult.status, 0, idResult.stderr)
        XCTAssertTrue(idResult.stderr.contains("invalidMessage"))

        let hugeThreshold = Data(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"initializationOptions":{"maxFileLines":1e300}}}"#.utf8
        )
        let thresholdResult = try runLSP(
            arguments: [],
            input: framed(hugeThreshold),
            closeInput: true
        )
        XCTAssertEqual(thresholdResult.status, 0, thresholdResult.stderr)
        XCTAssertFalse(thresholdResult.stderr.contains("Fatal error"))

        let hugePosition = Data(
            #"{"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file:///tmp/Test.swift"},"position":{"line":1e300,"character":0}}}"#.utf8
        )
        let positionResult = try runLSP(
            arguments: [],
            input: framed(hugePosition),
            closeInput: true
        )
        XCTAssertEqual(positionResult.status, 0, positionResult.stderr)
        XCTAssertFalse(positionResult.stderr.contains("Fatal error"))
    }

    private func runLSP(
        executableName: String = "swiftassist-lsp",
        arguments: [String],
        input: Data? = nil,
        closeInput: Bool = false
    ) throws -> ProcessResult {
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = try lspExecutable(named: executableName)
        process.arguments = arguments
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let terminated = XCTestExpectation(description: "\(executableName) terminates")
        process.terminationHandler = { _ in terminated.fulfill() }
        try process.run()
        if let input {
            try stdin.fileHandleForWriting.write(contentsOf: input)
        }
        if closeInput {
            try stdin.fileHandleForWriting.close()
        }

        let waitResult = XCTWaiter.wait(for: [terminated], timeout: 2)
        if waitResult != .completed {
            process.terminate()
            if !closeInput {
                // best-effort: preserve the timeout failure over pipe teardown
                try? stdin.fileHandleForWriting.close()
            }
            process.waitUntilExit()
            throw LSPHarnessError.timedOut(arguments)
        }
        if !closeInput {
            try stdin.fileHandleForWriting.close()
        }

        return ProcessResult(
            status: process.terminationStatus,
            stdout: String(
                decoding: stdout.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            ),
            stderr: String(
                decoding: stderr.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            )
        )
    }

    private func lspExecutable(named executableName: String) throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent(executableName)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return executable
    }

    private func framed(_ body: Data, headerName: String = "Content-Length") -> Data {
        var frame = Data("\(headerName): \(body.count)\r\n\r\n".utf8)
        frame.append(body)
        return frame
    }
}

private struct ProcessResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

private enum LSPHarnessError: Error {
    case timedOut([String])
}
