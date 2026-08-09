import Foundation

extension SwiftPMCompilerDiagnosticExporter {
    static func compilerIdentity(
        command: SwiftPMBuildDescription.Command,
        projectRoot: URL,
        runner: ProcessRunner
    ) throws -> (executable: URL, version: String) {
        let executable = URL(fileURLWithPath: command.executable).standardizedFileURL
        guard executable.path.hasPrefix("/"),
              executable.lastPathComponent == "swiftc",
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw SwiftPMCompilerDiagnosticCaptureError.unsafeCompiler(command.executable)
        }
        let result = try runner(executable, ["--version"], projectRoot, 64 * 1_024)
        guard result.status == 0,
              let version = String(data: result.output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty else {
            throw SwiftPMCompilerDiagnosticCaptureError.compilerLaunchFailed(
                "'\(command.executable) --version' did not complete successfully"
            )
        }
        return (executable, version)
    }

    static func runCompilerCapture(
        command: SwiftPMBuildDescription.Command,
        executable: URL,
        arguments: [String],
        projectRoot: URL,
        runner: ProcessRunner
    ) throws -> (result: ProcessResult, diagnostics: String) {
        let result: ProcessResult
        do {
            result = try runner(executable, arguments, projectRoot, maximumDiagnosticBytes)
        } catch let error as SwiftPMCompilerDiagnosticCaptureError {
            throw error
        } catch {
            throw SwiftPMCompilerDiagnosticCaptureError.compilerLaunchFailed(
                error.localizedDescription
            )
        }
        guard result.status == 0 else {
            throw SwiftPMCompilerDiagnosticCaptureError.compilerFailed(
                module: command.moduleName,
                status: result.status,
                diagnostics: boundedDiagnosticExcerpt(result.output)
            )
        }
        guard let diagnostics = String(data: result.output, encoding: .utf8) else {
            throw SwiftPMCompilerDiagnosticCaptureError.invalidDiagnosticStream(
                module: command.moduleName,
                detail: "output is not UTF-8"
            )
        }
        return (result, diagnostics)
    }

    static func boundedDiagnosticExcerpt(_ data: Data) -> String {
        let maximumExcerptBytes = 4 * 1_024
        return String(bytes: data.suffix(maximumExcerptBytes), encoding: .utf8) ??
            "<non-UTF-8 compiler output>"
    }

    static func runProcess(
        executable: URL,
        arguments: [String],
        currentDirectory: URL,
        maximumBytes: Int
    ) throws -> ProcessResult {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
        } catch {
            throw SwiftPMCompilerDiagnosticCaptureError.compilerLaunchFailed(
                error.localizedDescription
            )
        }

        var captured = Data()
        let handle = output.fileHandleForReading
        while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            captured.append(chunk)
            if captured.count > maximumBytes {
                process.terminate()
                process.waitUntilExit()
                throw SwiftPMCompilerDiagnosticCaptureError.outputLimitExceeded(
                    module: executable.lastPathComponent,
                    maximumBytes: maximumBytes
                )
            }
        }
        process.waitUntilExit()
        return ProcessResult(status: process.terminationStatus, output: captured)
    }
}
