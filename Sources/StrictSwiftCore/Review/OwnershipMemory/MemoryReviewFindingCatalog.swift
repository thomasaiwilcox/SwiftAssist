import Foundation

public enum MemoryReviewFindingCatalog {
    public static let ids: [String] = [
        "compiler-ownership-budget-regression",
        "compiler-ownership-evidence-incomparable",
        "copyable-unique-resource",
        "memory-evidence-missing",
        "memory-review-scope-incomplete",
        "memory-scenario-budget-regression",
        "ownership-cache-contract-drift",
        "ownership-contract-unresolved",
        "ownership-effect-introduced",
        "ownership-escape-forbidden",
        "ownership-lifecycle-drift",
        "ownership-model-violated",
        "ownership-owner-policy-unassessable",
        "ownership-owner-policy-violated",
        "ownership-policy-drift",
        "ownership-signature-closure-escape-changed",
        "ownership-signature-parameter-changed",
        "ownership-signature-result-changed",
        "ownership-terminal-operation-drift",
        "ownership-transfer-policy-violated",
        "ownership-zone-evidence-missing",
        "resource-terminal-path-missing",
        "runtime-memory-evidence-incomparable",
        "runtime-memory-insufficient-samples",
        "runtime-memory-observation",
        "runtime-memory-relative-baseline-zero",
        "runtime-memory-variance-exceeded",
        "runtime-process-termination-observed",
        "static-retention-cycle-candidate-growth",
        "strict-memory-safety-disabled",
        "unbounded-cache-policy",
        "unsafe-api-surface-growth",
        "unsafe-boundary-undocumented",
        "unsafe-exception-expired",
    ]

    public static func validate() throws {
        guard ids == ids.sorted() else {
            throw MemoryPolicyError.invalidDocument(
                "memory-review finding IDs must be deterministically sorted"
            )
        }
        guard Set(ids).count == ids.count else {
            throw MemoryPolicyError.invalidDocument("memory-review finding IDs must be unique")
        }
        guard ids.allSatisfy({
            $0.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil
        }) else {
            throw MemoryPolicyError.invalidDocument(
                "memory-review finding IDs must be lowercase kebab-case"
            )
        }
    }

    public static func contains(_ id: String) -> Bool {
        ids.binarySearch(id)
    }
}

private extension Array where Element == String {
    func binarySearch(_ value: String) -> Bool {
        var lower = startIndex
        var upper = endIndex
        while lower < upper {
            let middle = lower + distance(from: lower, to: upper) / 2
            if self[middle] == value { return true }
            if self[middle] < value {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return false
    }
}
