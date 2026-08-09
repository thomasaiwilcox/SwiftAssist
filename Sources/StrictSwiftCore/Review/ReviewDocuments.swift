import Foundation
import Yams

func isValidReviewDate(_ value: String) -> Bool {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .iso8601)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    return formatter.date(from: value).map { formatter.string(from: $0) == value } ?? false
}

public enum ReviewDocumentLoader {
    public static func discoverPolicy(in projectRoot: URL) throws -> ReviewPolicy? {
        for path in [
            ".swiftassist/review.yml", ".swiftassist/review.yaml",
            ".strictswift/review.yml", ".strictswift/review.yaml",
        ] {
            let url = projectRoot.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) {
                return try loadPolicy(from: url)
            }
        }
        return nil
    }

    public static func loadPolicy(from url: URL) throws -> ReviewPolicy {
        let source = try loadControlSource(from: url)
        try rejectUnknownKeys(
            source,
            allowed: [
                "": ["schema", "format", "budgets", "patterns", "exceptions", "testRunners", "allowNetworkPackageResolution"],
                "budgets": [
                    "maximumAddedSwiftFiles", "maximumAddedDeclarations", "maximumAddedProtocols",
                    "maximumSyntaxPublicAPIGrowth", "maximumAddedImports",
                ],
                "patterns[]": ["id", "subjects", "exemplars", "compare"],
                "subjects[]": ["module", "nameSuffix"],
                "exemplars[]": ["module", "symbol"],
                "exceptions[]": ["id", "check", "symbols", "rationale", "approvedBy", "reviewAfter"],
                "testRunners[]": ["id", "kind", "executable", "arguments", "timeoutSeconds"],
            ]
        )
        let policy = try YAMLDecoder().decode(ReviewPolicy.self, from: source)
        try validate(policy)
        return policy
    }

    static func validate(_ policy: ReviewPolicy) throws {
        guard policy.schemaVersion == ReviewPolicy.currentSchemaVersion,
              policy.format == "swiftassist-review-policy" else {
            throw ReviewError.unsupportedSchema("expected swiftassist-review-policy schema 1")
        }
        try validateBudget(policy.budgets)
        let identifiers = policy.patterns.map(\.id) + policy.exceptions.map(\.id) + policy.testRunners.map(\.id)
        guard identifiers.allSatisfy(isValidIdentifier), Set(identifiers).count == identifiers.count else {
            throw ReviewError.invalidDocument("pattern, exception, and test-runner IDs must be lowercase identifiers and unique")
        }
        guard policy.exceptions.allSatisfy({ !$0.rationale.isEmpty && !$0.approvedBy.isEmpty }) else {
            throw ReviewError.invalidDocument("review exceptions require rationale and approvedBy")
        }
        guard policy.patterns.allSatisfy({ pattern in
            !pattern.subjects.isEmpty && !pattern.exemplars.isEmpty && !pattern.compare.isEmpty &&
                Set(pattern.compare).count == pattern.compare.count &&
                pattern.subjects.allSatisfy { !$0.module.isEmpty && !$0.nameSuffix.isEmpty } &&
                pattern.exemplars.allSatisfy { !$0.module.isEmpty && !$0.symbol.isEmpty }
        }) else {
            throw ReviewError.invalidDocument("review patterns require non-empty subjects, exemplars, and unique comparison traits")
        }
        guard policy.exceptions.allSatisfy({
            !$0.check.isEmpty && !$0.symbols.isEmpty && $0.symbols.allSatisfy { !$0.isEmpty }
        }) else {
            throw ReviewError.invalidDocument("review exceptions require a named check and at least one symbol")
        }
        guard policy.exceptions.allSatisfy({ $0.reviewAfter.map(isValidReviewDate) ?? true }) else {
            throw ReviewError.invalidDocument("reviewAfter must be a valid YYYY-MM-DD date")
        }
        guard policy.testRunners.allSatisfy({ $0.timeoutSeconds > 0 }) else {
            throw ReviewError.invalidDocument("test-runner timeouts must be positive")
        }
        let supportedTraits: Set<String> = [
            "declaration-kind", "attributes", "inherited-types", "access-control",
            "member-names", "argument-labels", "method-effects", "mutability",
            "return-type-spellings", "imports", "target-membership",
            "observation-return-shape", "syntax-public-count",
            "isolation", "syntax-public-surface",
        ]
        guard policy.patterns.allSatisfy({ Set($0.compare).isSubset(of: supportedTraits) }) else {
            throw ReviewError.invalidDocument("pattern compare contains an unsupported syntax trait")
        }
        guard policy.testRunners.allSatisfy({ runner in
            switch runner.kind {
            case .swiftpm: return runner.executable == nil && runner.arguments == nil
            case .argv: return !(runner.executable ?? "").isEmpty
            }
        }) else {
            throw ReviewError.invalidDocument("swiftpm runners cannot declare argv fields and argv runners require executable")
        }
    }

    public static func loadSpecification(from url: URL) throws -> FeatureSpecification {
        let source = try loadControlSource(from: url)
        try rejectUnknownKeys(
            source,
            allowed: [
                "": ["schema", "format", "id", "summary", "scope", "requirements", "constraints", "requiredEvidence"],
                "scope": ["allowedPaths"],
                "requirements[]": ["id", "statement"],
                "constraints[]": ["id", "kind", "paths", "modules", "value", "maximum", "evidence"],
                "requiredEvidence[]": ["id", "requirement", "kind", "runner", "selector"],
            ]
        )
        let specification = try YAMLDecoder().decode(FeatureSpecification.self, from: source)
        try validate(specification)
        return specification
    }

    static func validate(_ specification: FeatureSpecification) throws {
        guard specification.schemaVersion == FeatureSpecification.currentSchemaVersion,
              specification.format == "swiftassist-feature-specification" else {
            throw ReviewError.unsupportedSchema("expected swiftassist-feature-specification schema 1")
        }
        guard !specification.feature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReviewError.invalidDocument("feature must not be empty")
        }
        let identifiers = specification.requirements.map(\.id) + specification.constraints.map(\.id) +
            (specification.requiredEvidence ?? []).map(\.id)
        guard isValidIdentifier(specification.feature),
              identifiers.allSatisfy(isValidIdentifier), Set(identifiers).count == identifiers.count else {
            throw ReviewError.invalidDocument("feature, requirement, constraint, and evidence IDs must be lowercase identifiers and unique")
        }
        let requirementIDs = Set(specification.requirements.map(\.id))
        guard (specification.requiredEvidence ?? []).allSatisfy({ requirementIDs.contains($0.requirement) }) else {
            throw ReviewError.invalidDocument("required evidence must reference a declared requirement")
        }
        let evidenceIDs = Set((specification.requiredEvidence ?? []).map(\.id))
        guard specification.constraints.filter({ $0.kind == .requiredEvidence }).allSatisfy({
            $0.evidence.map(evidenceIDs.contains) == true
        }) else {
            throw ReviewError.invalidDocument("required-evidence constraints must reference declared evidence")
        }
        let declaredPaths = (specification.scope?.allowedPaths ?? []) + specification.constraints.flatMap { $0.paths ?? [] }
        guard declaredPaths.allSatisfy({
            !$0.isEmpty && !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..")
        }) else {
            throw ReviewError.invalidDocument("feature paths must be project-relative and cannot escape the root")
        }
        guard specification.requirements.allSatisfy({
            !$0.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else {
            throw ReviewError.invalidDocument("feature requirements require a non-empty statement")
        }
        guard (specification.requiredEvidence ?? []).allSatisfy({
            isValidIdentifier($0.runner) &&
                !$0.selector.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else {
            throw ReviewError.invalidDocument("required evidence requires a valid runner ID and non-empty selector")
        }
        guard specification.constraints.allSatisfy(isValidConstraint) else {
            throw ReviewError.invalidDocument("feature constraints must contain exactly the fields required by their kind")
        }
    }

    private static func isValidConstraint(_ value: FeatureConstraint) -> Bool {
        switch value.kind {
        case .forbiddenImport:
            return value.paths?.isEmpty == false &&
                value.value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
                value.modules == nil && value.maximum == nil && value.evidence == nil
        case .maximumPublicSymbols:
            return value.maximum.map { $0 >= 0 } == true && value.paths == nil &&
                value.value == nil && value.evidence == nil
        case .requiredEvidence:
            return value.evidence?.isEmpty == false && value.paths == nil &&
                value.modules == nil && value.value == nil && value.maximum == nil
        }
    }

    private static func isValidIdentifier(_ value: String) -> Bool {
        value.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil
    }

    private static func validateBudget(_ budget: ReviewBudget?) throws {
        let values = [
            budget?.maximumNewFiles, budget?.maximumNewDeclarations,
            budget?.maximumNewProtocols, budget?.maximumPublicSymbols,
            budget?.maximumNewModuleDependencies,
        ].compactMap { $0 }
        guard values.allSatisfy({ $0 >= 0 }) else {
            throw ReviewError.invalidDocument("budget values must be non-negative")
        }
    }

    private static func loadControlSource(from url: URL) throws -> String {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ReviewError.invalidDocument("document exceeds 2 MiB")
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw ReviewError.invalidDocument("document must be UTF-8")
        }
        return source
    }

    private static func rejectUnknownKeys(
        _ source: String,
        allowed: [String: Set<String>]
    ) throws {
        guard let root = try Yams.load(yaml: source) as? [String: Any] else {
            throw ReviewError.invalidDocument("document root must be a mapping")
        }
        try validateMapping(root, path: "", allowed: allowed)
    }

    private static func validateMapping(
        _ mapping: [String: Any],
        path: String,
        allowed: [String: Set<String>]
    ) throws {
        if let keys = allowed[path] {
            let unknown = Set(mapping.keys).subtracting(keys)
            if let first = unknown.sorted().first {
                throw ReviewError.invalidDocument("unknown key '\(path.isEmpty ? first : path + "." + first)'")
            }
        }
        for (key, value) in mapping {
            let child = path.isEmpty ? key : path + "." + key
            if let childMapping = value as? [String: Any] {
                try validateMapping(childMapping, path: child, allowed: allowed)
            } else if let values = value as? [Any] {
                for item in values {
                    if let itemMapping = item as? [String: Any] {
                        try validateMapping(itemMapping, path: key + "[]", allowed: allowed)
                    }
                }
            }
        }
    }
}

public enum ReviewArtifactLoader {
    public static func loadChangeReview(from url: URL) throws -> ChangeReviewReport {
        let value: ChangeReviewReport = try strictDecode(from: url)
        try value.validateContract()
        return value
    }

    public static func loadRepositoryHealth(from url: URL) throws -> RepositoryHealthReport {
        let value: RepositoryHealthReport = try strictDecode(from: url)
        try value.validateContract()
        return value
    }

    public static func loadTestChallenge(from url: URL) throws -> TestChallengeReport {
        let value: TestChallengeReport = try strictDecode(from: url)
        try value.validateContract()
        return value
    }

    public static func loadReviewRequest(from url: URL) throws -> ReviewRequestArtifact {
        let value: ReviewRequestArtifact = try strictDecode(from: url)
        try value.validateContract()
        return value
    }

    /// Codable intentionally ignores unknown keys. Governance artifacts do not: their
    /// decoded, canonical representation is used as the recursive key schema so a
    /// misspelled nested field cannot silently disappear during ingestion.
    private static func strictDecode<T: Codable>(from url: URL) throws -> T {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ReviewError.invalidDocument("artifact exceeds 64 MiB")
        }
        let value = try JSONDecoder().decode(T.self, from: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let canonical = try encoder.encode(value)
        let suppliedObject = try JSONSerialization.jsonObject(with: data)
        let canonicalObject = try JSONSerialization.jsonObject(with: canonical)
        try rejectUnknownJSONKeys(suppliedObject, canonical: canonicalObject, path: "")
        return value
    }

    private static func rejectUnknownJSONKeys(
        _ supplied: Any,
        canonical: Any,
        path: String
    ) throws {
        if let supplied = supplied as? [String: Any],
           let canonical = canonical as? [String: Any] {
            let unknown = Set(supplied.keys).subtracting(canonical.keys)
            if let key = unknown.sorted().first {
                throw ReviewError.invalidDocument("unknown key '\(path.isEmpty ? key : path + "." + key)'")
            }
            for key in supplied.keys.sorted() {
                guard let canonicalValue = canonical[key] else { continue }
                try rejectUnknownJSONKeys(
                    supplied[key] as Any,
                    canonical: canonicalValue,
                    path: path.isEmpty ? key : path + "." + key
                )
            }
        } else if let supplied = supplied as? [Any],
                  let canonical = canonical as? [Any],
                  supplied.count == canonical.count {
            for index in supplied.indices {
                try rejectUnknownJSONKeys(
                    supplied[index], canonical: canonical[index], path: "\(path)[\(index)]"
                )
            }
        }
    }
}

public extension ReviewRequestArtifact {
    func validateContract() throws {
        guard schemaVersion == Self.currentSchemaVersion,
              format == "swiftassist-review-request" else {
            throw ReviewError.unsupportedSchema("expected swiftassist-review-request schema 1")
        }
        guard ReviewArtifactLoader.isSHA256(reviewPolicySHA256),
              featureSpecificationSHA256.map(ReviewArtifactLoader.isSHA256) ?? true,
              benchmarkSHA256.allSatisfy(ReviewArtifactLoader.isSHA256),
              evaluationDate.range(
                  of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$",
                  options: .regularExpression
              ) != nil else {
            throw ReviewError.invalidDocument("review-request bindings are invalid")
        }
        guard proposalReference.document == "swiftassist-change-quality-governance-proposal-v0.1.md" else {
            throw ReviewError.invalidDocument("review-request proposal reference is invalid")
        }
        guard !base.isEmpty, !candidate.isEmpty, !toolVersion.isEmpty,
              !proposalReference.relevantSections.isEmpty else {
            throw ReviewError.invalidDocument("review-request identity fields must not be empty")
        }
    }
}

public extension RepositoryHealthReport {
    func validateContract() throws {
        guard schemaVersion == Self.currentSchemaVersion,
              format == "swiftassist-repository-health" else {
            throw ReviewError.unsupportedSchema("expected swiftassist-repository-health schema 1")
        }
        guard proposalReference.document == "swiftassist-change-quality-governance-proposal-v0.1.md" else {
            throw ReviewError.invalidDocument("repository-health proposal reference is invalid")
        }
        let hashes = [
            snapshotSHA256, scopeIdentitySHA256, policySHA256,
            configurationSHA256, registrySHA256,
        ]
        guard hashes.allSatisfy(ReviewArtifactLoader.isSHA256) else {
            throw ReviewError.invalidDocument("repository-health identities must be SHA-256 values")
        }
        guard Set(metrics.map(\.id)).count == metrics.count else {
            throw ReviewError.invalidDocument("repository-health metric IDs must be unique")
        }
        guard metrics.allSatisfy({
            $0.snapshotSHA256 == snapshotSHA256 &&
                $0.configurationSHA256 == configurationSHA256 &&
                $0.registrySHA256 == registrySHA256
        }) else {
            throw ReviewError.invalidDocument("repository-health metric provenance does not match its report")
        }
        guard !proposalReference.relevantSections.isEmpty else {
            throw ReviewError.invalidDocument("repository-health proposal sections must not be empty")
        }
    }
}

public extension ChangeReviewReport {
    func validateContract() throws {
        guard schemaVersion == Self.currentSchemaVersion,
              format == "swiftassist-change-review" else {
            throw ReviewError.unsupportedSchema("expected swiftassist-change-review schema 1")
        }
        guard proposalReference.document == "swiftassist-change-quality-governance-proposal-v0.1.md" else {
            throw ReviewError.invalidDocument("change-review proposal reference is invalid")
        }
        let requiredHashes = [
            baseSnapshotSHA256, candidateSnapshotSHA256,
            baseSourceSnapshotSHA256, candidateSourceSnapshotSHA256,
            baseTopologySHA256, candidateTopologySHA256,
            analysisConfigurationSHA256, ruleRegistrySHA256, reviewPolicySHA256,
        ] + benchmarkSHA256
        guard requiredHashes.allSatisfy(ReviewArtifactLoader.isSHA256),
              featureSpecificationSHA256.map(ReviewArtifactLoader.isSHA256) ?? true else {
            throw ReviewError.invalidDocument("change-review identities must be SHA-256 values")
        }
        guard health.snapshotSHA256 == candidateSourceSnapshotSHA256,
              health.policySHA256 == reviewPolicySHA256,
              health.configurationSHA256 == analysisConfigurationSHA256,
              health.registrySHA256 == ruleRegistrySHA256 else {
            throw ReviewError.invalidDocument("change-review health bindings do not match the parent report")
        }
        try health.validateContract()
        let expectedPass = policyResults.allSatisfy(\.passed) &&
            requirements.allSatisfy { $0.outcome != .violated } &&
            !findings.contains(where: \.gateable)
        guard passed == expectedPass, !proposalReference.relevantSections.isEmpty else {
            throw ReviewError.invalidDocument("change-review outcome or proposal sections are inconsistent")
        }
    }
}

public extension TestChallengeReport {
    func validateContract() throws {
        guard schemaVersion == Self.currentSchemaVersion,
              format == "swiftassist-test-challenge" else {
            throw ReviewError.unsupportedSchema("expected swiftassist-test-challenge schema 1")
        }
        guard proposalReference.document == "swiftassist-change-quality-governance-proposal-v0.1.md" else {
            throw ReviewError.invalidDocument("test-challenge proposal reference is invalid")
        }
        guard ReviewArtifactLoader.isSHA256(reviewSnapshotSHA256),
              ReviewArtifactLoader.isSHA256(operatorRegistrySHA256),
              ReviewArtifactLoader.isSHA256(testScopeSHA256) else {
            throw ReviewError.invalidDocument("test-challenge identities must be SHA-256 values")
        }
        guard testMode == TestChallengeRequest.TestMode.full.rawValue ||
                testMode == TestChallengeRequest.TestMode.selected.rawValue else {
            throw ReviewError.invalidDocument("test-challenge mode must be full or selected")
        }
        guard killed == mutations.filter({ $0.outcome == .killed }).count,
              survived == mutations.filter({ $0.outcome == .survived }).count else {
            throw ReviewError.invalidDocument("test-challenge outcome totals do not match its mutations")
        }
        guard Set(mutations.map(\.id)).count == mutations.count,
              passed == (baselineTestsPassed && survived == 0),
              !proposalReference.relevantSections.isEmpty else {
            throw ReviewError.invalidDocument("test-challenge identities, outcome, or proposal sections are inconsistent")
        }
        guard Set(outputs.map(\.sha256)).count == outputs.count,
              outputs.allSatisfy({
                  ReviewArtifactIdentity.sha256(Data($0.content.utf8)) == $0.sha256
              }) else {
            throw ReviewError.invalidDocument("test-challenge outputs are not uniquely content-addressed")
        }
        let outputHashes = Set(outputs.map(\.sha256))
        let commands = controlCommands + mutations.flatMap(\.commands) +
            requirementEvidence.flatMap { $0.acceptedEvidence.map(\.command) }
        guard commands.allSatisfy({
            ReviewArtifactIdentity.sha256(Data($0.argv.joined(separator: "\0").utf8)) == $0.argvSHA256 &&
                outputHashes.contains($0.outputSHA256)
        }) else {
            throw ReviewError.invalidDocument("test-challenge command evidence is not bound to its argv and output")
        }
    }
}

private extension ReviewArtifactLoader {
    static func isSHA256(_ value: String) -> Bool {
        value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }
}
