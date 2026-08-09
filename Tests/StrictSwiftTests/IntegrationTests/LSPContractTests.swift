import Foundation
import XCTest

final class LSPContractTests: XCTestCase {
    func testConfigurationDiagnosticsHoverAndShutdown() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "swiftassist-lsp-contract-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            await removeTemporaryItem(at: root)
        }
        let source = root.appendingPathComponent("Fixture.swift")
        let sourceText = "func read(_ value: Int?) -> Int {\n    value!\n}\n"
        try sourceText.write(to: source, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = try lspExecutable()
        process.currentDirectoryURL = root
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()

        let requests: [[String: Any]] = [
            [
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": [
                    "rootUri": root.absoluteString,
                    "initializationOptions": [
                        "profile": "standard",
                        "rules": [
                            "safety": ["enabled": true, "severity": "warning"],
                        ],
                        "thresholds": [
                            "maxFileLines": 2,
                            "maxFunctionLines": 2,
                            "maxCyclomaticComplexity": 12,
                        ],
                    ],
                ],
            ],
            ["jsonrpc": "2.0", "method": "initialized", "params": [:]],
            [
                "jsonrpc": "2.0",
                "method": "textDocument/didOpen",
                "params": [
                    "textDocument": [
                        "uri": source.absoluteString,
                        "languageId": "swift",
                        "version": 1,
                        "text": sourceText,
                    ],
                ],
            ],
            [
                "jsonrpc": "2.0",
                "id": 2,
                "method": "textDocument/hover",
                "params": [
                    "textDocument": ["uri": source.absoluteString],
                    "position": ["line": 1, "character": 5],
                ],
            ],
            [
                "jsonrpc": "2.0",
                "method": "textDocument/didClose",
                "params": ["textDocument": ["uri": source.absoluteString]],
            ],
            ["jsonrpc": "2.0", "id": 3, "method": "shutdown", "params": NSNull()],
            ["jsonrpc": "2.0", "method": "exit", "params": NSNull()],
        ]
        for request in requests {
            try stdin.fileHandleForWriting.write(contentsOf: framed(request))
        }
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()

        let errorOutput = String(
            data: stderr.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, errorOutput)
        let messages = try decodedMessages(
            from: stdout.fileHandleForReading.readDataToEndOfFile()
        )
        try assertInitializeResponse(in: messages)
        try assertDiagnostics(in: messages)
        try assertDiagnosticsCleared(in: messages)
        try assertHoverResponse(in: messages)
        XCTAssertNotNil(message(id: 3, in: messages))
    }

    private func assertInitializeResponse(in messages: [[String: Any]]) throws {
        let response = try XCTUnwrap(message(id: 1, in: messages))
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let serverInfo = try XCTUnwrap(result["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo["name"] as? String, "SwiftAssist LSP")
    }

    private func assertDiagnostics(in messages: [[String: Any]]) throws {
        let notification = try XCTUnwrap(messages.first {
            $0["method"] as? String == "textDocument/publishDiagnostics"
        })
        let params = try XCTUnwrap(notification["params"] as? [String: Any])
        let diagnostics = try XCTUnwrap(params["diagnostics"] as? [[String: Any]])
        let forceUnwrap = try XCTUnwrap(diagnostics.first {
            $0["code"] as? String == "force-unwrap"
        })
        XCTAssertEqual((forceUnwrap["severity"] as? NSNumber)?.intValue, 2)
        XCTAssertNotNil(diagnostics.first { $0["code"] as? String == "file-length" })
        XCTAssertNotNil(diagnostics.first { $0["code"] as? String == "function-length" })
    }

    private func assertHoverResponse(in messages: [[String: Any]]) throws {
        let response = try XCTUnwrap(message(id: 2, in: messages))
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let contents = try XCTUnwrap(result["contents"] as? [String: Any])
        let markdown = try XCTUnwrap(contents["value"] as? String)
        XCTAssertTrue(markdown.contains("Force Unwrap"))
        XCTAssertTrue(markdown.contains("Severity:** Warning"))
        XCTAssertTrue(markdown.contains("Suggested Fixes"))
    }

    private func assertDiagnosticsCleared(in messages: [[String: Any]]) throws {
        let notifications = messages.filter {
            $0["method"] as? String == "textDocument/publishDiagnostics"
        }
        XCTAssertTrue(try notifications.contains { notification in
            let params = try XCTUnwrap(notification["params"] as? [String: Any])
            let diagnostics = try XCTUnwrap(params["diagnostics"] as? [[String: Any]])
            return diagnostics.isEmpty
        })
    }

    private func message(id: Int, in messages: [[String: Any]]) -> [String: Any]? {
        messages.first { ($0["id"] as? NSNumber)?.intValue == id }
    }

    private func lspExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("swiftassist-lsp")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return executable
    }

    private func framed(_ object: [String: Any]) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        var frame = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        frame.append(body)
        return frame
    }

    private func decodedMessages(from data: Data) throws -> [[String: Any]] {
        let separator = Data([13, 10, 13, 10])
        var cursor = data.startIndex
        var messages: [[String: Any]] = []
        while cursor < data.endIndex {
            let remaining = data[cursor...]
            let headerRange = try XCTUnwrap(remaining.range(of: separator))
            let header = String(decoding: data[cursor..<headerRange.lowerBound], as: UTF8.self)
            let lengthLine = try XCTUnwrap(
                header.split(separator: "\r\n").first {
                    $0.lowercased().hasPrefix("content-length:")
                }
            )
            let lengthComponents = lengthLine.split(separator: ":", maxSplits: 1)
            let lengthText = try XCTUnwrap(lengthComponents.last)
                .trimmingCharacters(in: .whitespaces)
            let length = try XCTUnwrap(Int(lengthText))
            let bodyStart = headerRange.upperBound
            let bodyEnd = data.index(bodyStart, offsetBy: length)
            let object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: data[bodyStart..<bodyEnd])
                    as? [String: Any]
            )
            messages.append(object)
            cursor = bodyEnd
        }
        return messages
    }
}
