import Foundation

/// Human-readable console reporter
public struct HumanReporter: Reporter {
    public init() {}

    public func generateReport(_ violations: [Violation]) throws -> String {
        return try generateReport(violations, metadata: nil)
    }
    
    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?) throws -> String {
        let violations = ReportingOrder.findings(violations)
        var result = metadata.map(metadataPreamble) ?? ""
        
        guard !violations.isEmpty else {
            return result + "✅ No violations found.\n"
        }

        result += findingsSection(violations)
        result += summary(for: violations)
        return result
    }

    private func metadataPreamble(_ metadata: AnalysisMetadata) -> String {
        var result = modeHeader(metadata)
        result += "⚙️ Profile: \(metadata.profile.rawValue)\n"
        result += "🎯 Source scope: \(metadata.analysisScope.rawValue)\n"
        for warning in metadata.classificationWarnings {
            result += "   ⚠️ \(warning)\n"
        }
        return result
    }

    private func findingsSection(_ violations: [Violation]) -> String {
        var result = ""
        let violationsByRole = Dictionary(grouping: violations) {
            $0.sourceRole ?? .production
        }
        let orderedRoles: [SourceRole] = [.production, .test]
        for role in orderedRoles {
            guard let roleViolations = violationsByRole[role], !roleViolations.isEmpty else {
                continue
            }
            result += "\n\(role == .test ? "🧪 Tests" : "🚀 Production")\n"
            let violationsByFile = Dictionary(grouping: roleViolations) {
                $0.location.file.path
            }.sorted { $0.key < $1.key }

            for (file, fileViolations) in violationsByFile {
                result += "\n📁 \(file)\n"
                result += String(repeating: "-", count: file.count + 2) + "\n"

                for violation in fileViolations {
                    result += renderedFinding(violation)
                }
            }
        }
        return result
    }

    private func renderedFinding(_ violation: Violation) -> String {
        let displayedSeverity = violation.gateable
            ? violation.severity
            : advisoryDisplaySeverity(violation.severity)
        let icon = severityIcon(displayedSeverity)
        let evidenceLabel = violation.gateable ? "DETERMINISTIC" : "ADVISORY"
        var result = "\(icon) \(displayedSeverity.rawValue.uppercased()) [\(evidenceLabel); \(violation.category.rawValue.uppercased()).\(violation.ruleId)]\n"
        result += "   Line \(violation.location.line): \(violation.message)\n"

        if !violation.relatedLocations.isEmpty {
            result += "   Related occurrences:\n"
            for location in violation.relatedLocations {
                result += "     • \(location.file.path):\(location.line):\(location.column)\n"
            }
        }
        if !violation.suggestedFixes.isEmpty {
            result += "   Suggested fixes:\n"
            for fix in violation.suggestedFixes {
                result += "     • \(fix)\n"
            }
        }
        return result
    }

    private func summary(for violations: [Violation]) -> String {
        let errors = violations.filter { $0.gateable && $0.severity == .error }.count
        let advisory = violations.filter { !$0.gateable }.count
        let warnings = violations.filter { violation in
            let displayed = violation.gateable
                ? violation.severity
                : advisoryDisplaySeverity(violation.severity)
            return displayed == .warning
        }.count
        let others = violations.count - errors - warnings

        var result = "\n📊 Summary: \(violations.count) finding(s)"
        if errors > 0 {
            result += " (\(errors) gateable error(s))"
        }
        if advisory > 0 {
            result += " (\(advisory) advisory)"
        }
        if warnings > 0 {
            result += " (\(warnings) warning(s))"
        }
        if others > 0 {
            result += " (\(others) other)"
        }
        result += "\n"
        return result
    }

    private func severityIcon(_ severity: DiagnosticSeverity) -> String {
        switch severity {
        case .error: return "❌"
        case .warning: return "⚠️"
        case .info: return "ℹ️"
        case .hint: return "💡"
        }
    }

    private func advisoryDisplaySeverity(_ severity: DiagnosticSeverity) -> DiagnosticSeverity {
        severity == .error ? .warning : severity
    }
    
    private func modeHeader(_ metadata: AnalysisMetadata) -> String {
        let modeIcon: String
        
        switch metadata.semanticMode {
        case .off:
            modeIcon = "📝"
        case .hybrid:
            modeIcon = "🔬"
        case .full:
            modeIcon = "🧬"
        case .auto:
            modeIcon = "🔄"
        }
        
        var header = "\(modeIcon) Analysis mode: \(metadata.semanticMode.rawValue)"
        header += " (\(metadata.modeSource))\n"
        
        if let degradedFrom = metadata.degradedFrom {
            header += "   ⚠️ Degraded from \(degradedFrom.rawValue)"
            if let reason = metadata.degradationReason {
                header += ": \(reason)"
            }
            header += "\n"
        }
        
        return header
    }
}
