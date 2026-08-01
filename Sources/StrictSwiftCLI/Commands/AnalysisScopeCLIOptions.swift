import ArgumentParser
import StrictSwiftCore

struct AnalysisScopeCLIOptions: ParsableArguments {
    @Option(name: .long, help: "Source scope (production|tests|all)")
    var scope: String?

    @Option(name: .long, help: "Test policy (relaxed|strict|test-rules-only)")
    var testPolicy: String?

    @Option(name: .long, help: "Authoritative role for all input paths (production|test)")
    var sourceRole: String?

    func resolve() throws -> ResolvedAnalysisScopeCLIOptions {
        let resolvedRole: SourceRole?
        if let sourceRole {
            guard let role = SourceRole(rawValue: sourceRole.lowercased()) else {
                throw ValidationError(
                    "Unknown source role '\(sourceRole)'. Expected production or test."
                )
            }
            resolvedRole = role
        } else {
            resolvedRole = nil
        }

        let resolvedScope: AnalysisScope?
        if let scope {
            guard let value = AnalysisScope(rawValue: scope.lowercased()) else {
                throw ValidationError(
                    "Unknown scope '\(scope)'. Expected production, tests, or all."
                )
            }
            resolvedScope = value
        } else {
            resolvedScope = resolvedRole == .test ? .tests : nil
        }

        let resolvedTestPolicy: TestAnalysisPolicy?
        if let testPolicy {
            guard let value = TestAnalysisPolicy(rawValue: testPolicy.lowercased()) else {
                throw ValidationError(
                    "Unknown test policy '\(testPolicy)'. Expected relaxed, strict, or test-rules-only."
                )
            }
            resolvedTestPolicy = value
        } else {
            resolvedTestPolicy = nil
        }

        return ResolvedAnalysisScopeCLIOptions(
            scope: resolvedScope,
            testPolicy: resolvedTestPolicy,
            sourceRole: resolvedRole
        )
    }
}

struct ResolvedAnalysisScopeCLIOptions {
    let scope: AnalysisScope?
    let testPolicy: TestAnalysisPolicy?
    let sourceRole: SourceRole?
}
