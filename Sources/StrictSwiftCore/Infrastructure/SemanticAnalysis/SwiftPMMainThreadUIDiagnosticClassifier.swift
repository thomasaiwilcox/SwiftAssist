import Foundation

/// Specializes the compiler's general actor-isolation diagnostic when its
/// stable declaration note identifies an AppKit or UIKit property in the exact
/// SDK selected by the replayed SwiftPM command.
enum SwiftPMMainThreadUIDiagnosticClassifier {
    static let ruleId = "main-thread-ui"
    static let diagnosticId = "actor_isolated_non_self_reference"
    static let placeholderRuleId = "swiftassist-main-thread-ui-candidate"

    private static let declarationDiagnosticId = "actor_mutable_state"
    private static let supportedFrameworks: Set<String> = [
        "AppKit.framework", "UIKit.framework"
    ]
    private static let headerPattern =
        #"^(.+):([0-9]+):([0-9]+): (error|warning|note): (.+) \[([A-Za-z0-9_.-]+)\](?: \[#[^\]]+\])?$"#
    private static let diagnosticPrefixPattern =
        #"^.+:[0-9]+:[0-9]+: (?:error|warning|note): "#

    static func classify(
        _ findings: [CompilerDiagnosticEvidence],
        diagnostics: String,
        command: SwiftPMBuildDescription.Command,
        projectRoot: URL,
        requestedRuleIds: Set<String>
    ) throws -> [CompilerDiagnosticEvidence] {
        guard requestedRuleIds.contains(ruleId) else { return findings }
        let sdkRoot = try SwiftPMCompilerDiagnosticCapturePolicy.sdkRoot(for: command)
        let groups = try diagnosticGroups(
            diagnostics,
            moduleName: command.moduleName,
            projectRoot: projectRoot,
            sdkRoot: sdkRoot
        )
        var result: [CompilerDiagnosticEvidence] = []
        result.reserveCapacity(findings.count * 2)
        for finding in findings {
            guard finding.diagnosticId == diagnosticId,
                  finding.ruleId == "actor-isolation" || finding.ruleId == placeholderRuleId else {
                result.append(finding)
                continue
            }
            let key = DiagnosticLocation(
                file: projectRoot.appendingPathComponent(finding.file)
                    .resolvingSymlinksInPath().standardizedFileURL.path,
                line: finding.line,
                column: finding.column
            )
            guard let group = groups[key] else {
                throw SwiftPMCompilerDiagnosticCaptureError.invalidDiagnosticStream(
                    module: command.moduleName,
                    detail: "\(diagnosticId) at \(finding.file):\(finding.line):\(finding.column) " +
                        "has no matching diagnostic group"
                )
            }
            if finding.ruleId == "actor-isolation" { result.append(finding) }
            guard let framework = group.framework else { continue }
            result.append(specializedFinding(finding, framework: framework))
        }
        return result
    }

    private static func diagnosticGroups(
        _ diagnostics: String,
        moduleName: String,
        projectRoot: URL,
        sdkRoot: URL
    ) throws -> [DiagnosticLocation: DiagnosticGroup] {
        let header = try NSRegularExpression(pattern: headerPattern)
        let prefix = try NSRegularExpression(pattern: diagnosticPrefixPattern)
        var groups: [DiagnosticLocation: DiagnosticGroup] = [:]
        var current: DiagnosticLocation?
        for line in diagnostics.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = header.firstMatch(in: line, range: range) else {
                if current != nil, prefix.firstMatch(in: line, range: range) != nil {
                    throw SwiftPMCompilerDiagnosticCaptureError.invalidDiagnosticStream(
                        module: moduleName,
                        detail: "an actor-isolation diagnostic note lacks a stable diagnostic ID: \(line)"
                    )
                }
                continue
            }
            let values = captures(match, in: line)
            let severity = values[4]
            let id = values[6]
            if severity == "error" || severity == "warning" {
                current = id == diagnosticId
                    ? location(file: values[1], line: values[2], column: values[3], root: projectRoot)
                    : nil
                if let current { groups[current] = DiagnosticGroup(framework: nil) }
            } else if id == declarationDiagnosticId, let current,
                      let framework = uiFramework(for: values[1], sdkRoot: sdkRoot) {
                groups[current] = DiagnosticGroup(framework: framework)
            }
        }
        return groups
    }

    private static func captures(
        _ match: NSTextCheckingResult,
        in line: String
    ) -> [String] {
        (0..<match.numberOfRanges).map { index in
            guard let range = Swift.Range<String.Index>(match.range(at: index), in: line) else {
                return ""
            }
            return String(line[range])
        }
    }

    private static func location(
        file: String,
        line: String,
        column: String,
        root: URL
    ) -> DiagnosticLocation? {
        guard let lineNumber = Int(line), let columnNumber = Int(column) else { return nil }
        let url = file.hasPrefix("/")
            ? URL(fileURLWithPath: file)
            : root.appendingPathComponent(file)
        return DiagnosticLocation(
            file: url.resolvingSymlinksInPath().standardizedFileURL.path,
            line: lineNumber,
            column: columnNumber
        )
    }

    private static func uiFramework(for path: String, sdkRoot: URL) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let noteURL = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        guard noteURL.path.hasPrefix(sdkRoot.path + "/") else { return nil }
        return noteURL.pathComponents.first(where: supportedFrameworks.contains)?
            .replacingOccurrences(of: ".framework", with: "")
    }

    private static func specializedFinding(
        _ finding: CompilerDiagnosticEvidence,
        framework: String
    ) -> CompilerDiagnosticEvidence {
        var context = finding.supportingContext
        context["compilerDeclarationFramework"] = framework
        context["swiftassistDiagnosticClassifier"] = "sdk-framework-declaration-note"
        return CompilerDiagnosticEvidence(
            ruleId: ruleId,
            invocationId: finding.invocationId,
            factKind: finding.factKind,
            diagnosticId: finding.diagnosticId,
            declarationUSR: finding.declarationUSR,
            message: finding.message,
            file: finding.file,
            line: finding.line,
            column: finding.column,
            matchedConstruct: finding.matchedConstruct,
            supportingContext: context
        )
    }

    private struct DiagnosticLocation: Hashable {
        let file: String
        let line: Int
        let column: Int
    }

    private struct DiagnosticGroup {
        let framework: String?
    }
}
