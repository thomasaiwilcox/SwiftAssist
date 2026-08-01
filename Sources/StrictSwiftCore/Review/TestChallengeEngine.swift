import Foundation
import SwiftParser
import SwiftSyntax

public struct TestChallengeRequest: Sendable {
    public enum TestMode: String, Sendable { case full, selected }
    public let projectRoot: URL
    public let review: ChangeReviewReport
    public let maximumMutations: Int
    public let operatorIDs: Set<String>
    public let allowNetworkPackageResolution: Bool
    public let timeoutSeconds: Int
    public let testMode: TestMode
    public let policy: ReviewPolicy?
    public let specification: FeatureSpecification?

    public init(
        projectRoot: URL,
        review: ChangeReviewReport,
        maximumMutations: Int = 8,
        operatorIDs: Set<String> = [],
        allowNetworkPackageResolution: Bool = false,
        timeoutSeconds: Int = 600,
        testMode: TestMode = .full,
        policy: ReviewPolicy? = nil,
        specification: FeatureSpecification? = nil
    ) {
        self.projectRoot = projectRoot
        self.review = review
        self.maximumMutations = maximumMutations
        self.operatorIDs = operatorIDs
        self.allowNetworkPackageResolution = allowNetworkPackageResolution
        self.timeoutSeconds = timeoutSeconds
        self.testMode = testMode
        self.policy = policy
        self.specification = specification
    }
}

public struct TestChallengeEngine: Sendable {
    public static let operators: [ReviewMutationOperator] = [
        ReviewMutationOperator(
            id: "boolean-literal", summary: "Invert true and false literals.",
            supportedShape: "BooleanLiteralExprSyntax literal token"
        ),
        ReviewMutationOperator(
            id: "comparison-boundary", summary: "Swap strict and inclusive comparison boundaries.",
            supportedShape: "BinaryOperatorExprSyntax in a parsed infix or sequence expression"
        ),
        ReviewMutationOperator(
            id: "emitted-event", summary: "Remove one standalone emit, send, or yield call.",
            supportedShape: "Standalone FunctionCallExprSyntax ending in emit/send/yield"
        ),
        ReviewMutationOperator(
            id: "empty-collection-return", summary: "Replace a non-empty array-literal return with an empty array.",
            supportedShape: "ReturnStmtSyntax containing a non-empty ArrayExprSyntax"
        ),
        ReviewMutationOperator(
            id: "nil-optional-return", summary: "Replace an explicit Optional.some return with nil.",
            supportedShape: "ReturnStmtSyntax containing Optional.some(...) or .some(...)"
        ),
        ReviewMutationOperator(
            id: "state-transition", summary: "Remove one standalone assignment expression.",
            supportedShape: "Standalone parsed infix or sequence expression with AssignmentExprSyntax"
        ),
    ]

    public init() {}

    public func challenge(_ request: TestChallengeRequest) throws -> TestChallengeReport {
        guard request.maximumMutations > 0 else {
            throw ReviewError.invalidRequest("maximumMutations must be greater than zero")
        }
        let root = request.projectRoot.resolvingSymlinksInPath().standardizedFileURL
        guard try ChangeReviewEngine().repositoryContentSHA256(at: root) == request.review.candidateSnapshotSHA256 else {
            throw ReviewError.invalidRequest("review artifact is stale for the current repository-content snapshot")
        }
        guard documentIdentity(request.policy) == request.review.reviewPolicySHA256 else {
            throw ReviewError.invalidRequest("review policy does not match the review artifact")
        }
        let specificationIdentity = request.specification.map { documentIdentity($0) }
        guard specificationIdentity == request.review.featureSpecificationSHA256 else {
            throw ReviewError.invalidRequest("feature specification does not match the review artifact")
        }
        if request.allowNetworkPackageResolution && request.policy?.allowNetworkPackageResolution != true {
            throw ReviewError.invalidRequest(
                "network package resolution requires allowNetworkPackageResolution in the bound review policy"
            )
        }
        let selectedOperators = request.operatorIDs.isEmpty
            ? Set(Self.operators.map(\.id))
            : request.operatorIDs
        let known = Set(Self.operators.map(\.id))
        let unknown = selectedOperators.subtracting(known)
        guard unknown.isEmpty else {
            throw ReviewError.invalidRequest("unknown mutation operator(s): \(unknown.sorted().joined(separator: ", "))")
        }
        let changedSwift = request.review.files.filter {
            ($0.kind == .added || $0.kind == .modified) &&
                $0.path.hasSuffix(".swift") && $0.sourceRole == .production
        }
        for delta in changedSwift {
            guard let expected = delta.afterSHA256 else { continue }
            let data = try Data(contentsOf: root.appendingPathComponent(delta.path))
            guard SHA256Digest.hexDigest(data) == expected else {
                throw ReviewError.invalidRequest("review artifact is stale for '\(delta.path)'")
            }
        }
        let candidates = try mutationCandidates(
            root: root,
            paths: changedSwift.map(\.path),
            selectedOperators: selectedOperators
        ).prefix(request.maximumMutations)
        let controlShadow = try VerificationWorkspace.create(projectRoot: root)
        defer { controlShadow.cleanup() }
        let controlCommands = try testCommands(root: controlShadow.root, request: request)
        let controls: [(BoundTestCommand, VerificationProcessResult)] = try controlCommands.map { bound in
            let result = try runTests(
                root: controlShadow.root, command: bound.argv,
                denyNetwork: !request.allowNetworkPackageResolution,
                protectedRoot: bound.protectActiveWrites ? root : nil,
                timeoutSeconds: min(request.timeoutSeconds, bound.timeoutSeconds)
            )
            return (bound, result)
        }
        let controlRecords = controls.map { commandRecord(.control, $0.0.argv, $0.1) }
        var executionOutputs: [String: String] = [:]
        for control in controls {
            executionOutputs[SHA256Digest.hexDigest(control.1.output)] = control.1.output
        }
        let registryIdentity = Self.operators.map {
            "\($0.id)|\($0.version)|\($0.summary)|\($0.supportedShape)"
        }.joined(separator: "\n")
        let testScopeSHA256 = testScopeIdentity(request)
        if controls.contains(where: { $0.1.exitCode != 0 }) {
            let timedOut = controls.contains { $0.1.timedOut }
            let unavailable = candidates.map { candidate in
                ReviewMutationResult(
                    id: mutationID(candidate), operatorID: candidate.operatorID,
                    path: candidate.path, line: candidate.line,
                    original: candidate.original, mutation: candidate.replacement,
                    outcome: .unassessable, commands: controlRecords,
                    detail: timedOut
                        ? "The unmutated control timed out; mutation evidence is unavailable."
                        : "The unmutated control was not green; mutation evidence is unavailable."
                )
            }
            return TestChallengeReport(
                schemaVersion: 1, format: "swiftassist-test-challenge",
                proposalReference: ReviewProposalReference(
                    relevantSections: ["§6.2 review challenge", "§12 Test evidence", "§18.2 Mutation gates"]
                ),
                reviewSnapshotSHA256: request.review.candidateSnapshotSHA256,
                operatorRegistrySHA256: SHA256Digest.hexDigest(registryIdentity),
                testScopeSHA256: testScopeSHA256,
                baselineTestsPassed: false, testMode: request.testMode.rawValue,
                controlCommands: controlRecords,
                requirementEvidence: request.testMode == .selected
                    ? requirementResults(specification: request.specification, controls: controls)
                    : [],
                mutations: unavailable, outputs: encodedOutputs(executionOutputs),
                killed: 0, survived: 0,
                limitations: ["Mutation interpretation requires a green unmutated control."] + generatedLineageLimitations(request),
                passed: false
            )
        }
        var results: [ReviewMutationResult] = []
        for candidate in candidates {
            do {
                let shadow = try VerificationWorkspace.create(projectRoot: root)
                defer { shadow.cleanup() }
                let url = shadow.root.appendingPathComponent(candidate.path)
                var data = try Data(contentsOf: url)
                guard data.count >= candidate.endOffset else { continue }
                data.replaceSubrange(candidate.startOffset..<candidate.endOffset, with: Data(candidate.replacement.utf8))
                try data.write(to: url, options: .atomic)
                let source = String(decoding: data, as: UTF8.self)
                let parseFailed = Parser.parse(source: source).hasError
                let parseRecord = ReviewCommandRecord(
                    phase: .parse, argv: ["swift-parser", candidate.path],
                    exitCode: parseFailed ? 1 : 0, timedOut: false,
                    durationSeconds: 0,
                    output: parseFailed ? "Parser recovery nodes detected in \(candidate.path)." : ""
                )
                executionOutputs[parseRecord.outputSHA256] = parseRecord.outputExcerpt
                if MutationOutcomeClassifier.outcome(parseFailed: parseFailed, build: nil, tests: nil) == .invalid {
                    results.append(ReviewMutationResult(
                        id: mutationID(candidate), operatorID: candidate.operatorID,
                        path: candidate.path, line: candidate.line,
                        original: candidate.original, mutation: candidate.replacement,
                        outcome: .invalid, commands: [parseRecord],
                        detail: "The mutated source did not parse."
                    ))
                    continue
                }
                guard let buildCommand = buildCommand(root: shadow.root) else {
                    results.append(ReviewMutationResult(
                        id: mutationID(candidate), operatorID: candidate.operatorID,
                        path: candidate.path, line: candidate.line,
                        original: candidate.original, mutation: candidate.replacement,
                        outcome: .unassessable, commands: [parseRecord],
                        detail: "No typed build capability is available for this repository."
                    ))
                    continue
                }
                let build = try runCommand(
                    root: shadow.root, command: buildCommand,
                    denyNetwork: !request.allowNetworkPackageResolution,
                    protectedRoot: root,
                    timeoutSeconds: request.timeoutSeconds
                )
                let buildRecord = commandRecord(.build, buildCommand, build)
                executionOutputs[buildRecord.outputSHA256] = build.output
                if let terminal = MutationOutcomeClassifier.outcome(
                    parseFailed: false,
                    build: MutationPhaseObservation(exitCode: build.exitCode, timedOut: build.timedOut),
                    tests: nil
                ) {
                    results.append(ReviewMutationResult(
                        id: mutationID(candidate), operatorID: candidate.operatorID,
                        path: candidate.path, line: candidate.line,
                        original: candidate.original, mutation: candidate.replacement,
                        outcome: terminal,
                        commands: [parseRecord, buildRecord],
                        detail: build.timedOut ? "The mutation build timed out." : "The mutation did not compile."
                    ))
                    continue
                }
                var testRecords: [ReviewCommandRecord] = []
                var testObservations: [MutationPhaseObservation] = []
                for bound in try testCommands(root: shadow.root, request: request) {
                    let run = try runTests(
                        root: shadow.root, command: bound.argv,
                        denyNetwork: !request.allowNetworkPackageResolution,
                        protectedRoot: bound.protectActiveWrites ? root : nil,
                        timeoutSeconds: min(request.timeoutSeconds, bound.timeoutSeconds)
                    )
                    testRecords.append(commandRecord(.test, bound.argv, run))
                    executionOutputs[SHA256Digest.hexDigest(run.output)] = run.output
                    testObservations.append(MutationPhaseObservation(exitCode: run.exitCode, timedOut: run.timedOut))
                    if run.timedOut || run.exitCode != 0 { break }
                }
                let outcome = MutationOutcomeClassifier.outcome(
                    parseFailed: false,
                    build: MutationPhaseObservation(exitCode: build.exitCode, timedOut: build.timedOut),
                    tests: testObservations
                ) ?? .unassessable
                results.append(ReviewMutationResult(
                    id: mutationID(candidate),
                    operatorID: candidate.operatorID,
                    path: candidate.path,
                    line: candidate.line,
                    original: candidate.original,
                    mutation: candidate.replacement,
                    outcome: outcome,
                    commands: [parseRecord, buildRecord] + testRecords,
                    detail: outcome == .survived ? "The mutation compiled and selected tests passed." :
                        outcome == .killed ? "The mutation compiled and selected tests failed." : "The test command timed out."
                ))
            }
        }
        let killed = results.filter { $0.outcome == .killed }.count
        let survived = results.filter { $0.outcome == .survived }.count
        guard try ChangeReviewEngine().repositoryContentSHA256(at: root) == request.review.candidateSnapshotSHA256 else {
            throw ReviewError.invalidRequest("active candidate changed while mutation challenge was running")
        }
        let requirementEvidence = request.testMode == .selected
            ? requirementResults(specification: request.specification, controls: controls)
            : []
        return TestChallengeReport(
            schemaVersion: 1,
            format: "swiftassist-test-challenge",
            proposalReference: ReviewProposalReference(
                relevantSections: ["§6.2 review challenge", "§12 Test evidence", "§18.2 Mutation gates"]
            ),
            reviewSnapshotSHA256: request.review.candidateSnapshotSHA256,
            operatorRegistrySHA256: SHA256Digest.hexDigest(registryIdentity),
            testScopeSHA256: testScopeSHA256,
            baselineTestsPassed: true,
            testMode: request.testMode.rawValue,
            controlCommands: controlRecords,
            requirementEvidence: requirementEvidence,
            mutations: results,
            outputs: encodedOutputs(executionOutputs),
            killed: killed,
            survived: survived,
            limitations: [
                "Operators are syntax-token bounded and restricted to files changed by the supplied review artifact.",
                request.testMode == .full
                    ? "The full configured test command is used."
                    : "Selected tests come only from explicit feature-specification selectors; no name-based completeness is claimed.",
                "Compile-invalid mutations are reported separately and do not count as killed.",
                "Mutations execute only in disposable shadow workspaces and are never published.",
            ] + generatedLineageLimitations(request),
            passed: survived == 0
        )
    }
}

private extension TestChallengeEngine {
    struct BoundTestCommand {
        let evidence: FeatureRequiredEvidence?
        let argv: [String]
        let timeoutSeconds: Int
        let protectActiveWrites: Bool
    }

    struct Candidate {
        let operatorID: String
        let path: String
        let line: Int
        let startOffset: Int
        let endOffset: Int
        let original: String
        let replacement: String
    }

    func mutationCandidates(
        root: URL,
        paths: [String],
        selectedOperators: Set<String>
    ) throws -> [Candidate] {
        var result: [Candidate] = []
        for path in paths.sorted() {
            let file = try SourceFile(url: root.appendingPathComponent(path))
            let collector = MutationShapeCollector(selectedOperators: selectedOperators)
            collector.walk(file.tree)
            for site in collector.sites {
                let location = file.cachedLocationConverter.location(
                    for: AbsolutePosition(utf8Offset: site.startOffset)
                )
                result.append(Candidate(
                    operatorID: site.operatorID, path: path, line: location.line,
                    startOffset: site.startOffset, endOffset: site.endOffset,
                    original: site.original, replacement: site.replacement
                ))
            }
        }
        return result.sorted { ($0.path, $0.line, $0.startOffset, $0.operatorID) <
            ($1.path, $1.line, $1.startOffset, $1.operatorID) }
    }

    func testCommands(root: URL, request: TestChallengeRequest) throws -> [BoundTestCommand] {
        if request.testMode == .selected {
            guard let evidence = request.specification?.requiredEvidence, !evidence.isEmpty else {
                throw ReviewError.invalidRequest("selected tests require feature-specification requiredEvidence")
            }
            return try evidence.sorted { $0.id < $1.id }.map { item in
                guard let runner = request.policy?.testRunners.first(where: { $0.id == item.runner }) else {
                    throw ReviewError.invalidRequest("feature evidence references unavailable test runner '\(item.runner)'")
                }
                return BoundTestCommand(
                    evidence: item,
                    argv: try renderTestCommand(root: root, runner: runner, selectors: [item.selector], selected: true),
                    timeoutSeconds: runner.timeoutSeconds,
                    protectActiveWrites: true
                )
            }
        }
        if let runner = request.policy?.testRunners.first {
            return [BoundTestCommand(
                evidence: nil,
                argv: try renderTestCommand(root: root, runner: runner, selectors: [], selected: false),
                timeoutSeconds: runner.timeoutSeconds,
                protectActiveWrites: true
            )]
        }
        return [BoundTestCommand(
            evidence: nil, argv: swiftPMTestCommand(root: root, selectors: []),
            timeoutSeconds: request.timeoutSeconds,
            protectActiveWrites: true
        )]
    }

    func renderTestCommand(
        root: URL, runner: ReviewTestRunner, selectors: [String], selected: Bool
    ) throws -> [String] {
        switch runner.kind {
        case .swiftpm:
            return swiftPMTestCommand(root: root, selectors: selectors)
        case .argv:
            guard let executable = runner.executable, !executable.isEmpty else {
                throw ReviewError.invalidDocument("argv test runner \(runner.id) requires executable")
            }
            let selector = selectors.map(NSRegularExpression.escapedPattern).joined(separator: "|")
            let arguments = (runner.arguments ?? []).map { $0.replacingOccurrences(of: "{selector}", with: selector) }
            if selected && !(runner.arguments ?? []).contains(where: { $0.contains("{selector}") }) {
                throw ReviewError.invalidDocument("selected argv runner \(runner.id) requires a {selector} argument placeholder")
            }
            let resolved = executable.hasPrefix("/")
                ? URL(fileURLWithPath: executable).standardizedFileURL
                : root.appendingPathComponent(executable).standardizedFileURL
            guard executable.hasPrefix("/") || resolved.path.hasPrefix(root.path + "/") else {
                throw ReviewError.invalidDocument("test-runner executable escapes the project root")
            }
            return [executable.hasPrefix("/") ? executable : resolved.path] + arguments
        }
    }

    func swiftPMTestCommand(root: URL, selectors: [String]) -> [String] {
        let script = root.appendingPathComponent("Scripts/run-tests.sh")
        let selection = selectors.isEmpty
            ? []
            : ["--filter", selectors.map(NSRegularExpression.escapedPattern).joined(separator: "|")]
        if FileManager.default.isExecutableFile(atPath: script.path) {
            return [script.path, "--disable-sandbox", "--disable-automatic-resolution"] + selection
        }
        return ["swift", "test", "--disable-sandbox", "--disable-automatic-resolution"] + selection
    }

    func runTests(
        root: URL, command: [String], denyNetwork: Bool,
        protectedRoot: URL?, timeoutSeconds: Int
    ) throws -> VerificationProcessResult {
        try runCommand(
            root: root, command: command,
            denyNetwork: denyNetwork, protectedRoot: protectedRoot,
            timeoutSeconds: timeoutSeconds
        )
    }

    func runCommand(
        root: URL, command: [String], denyNetwork: Bool,
        protectedRoot: URL?, timeoutSeconds: Int
    ) throws -> VerificationProcessResult {
        guard let executable = command.first else {
            throw ReviewError.invalidRequest("empty verification command")
        }
        return VerificationProcessRunner.run(
            executable: executable,
            arguments: Array(command.dropFirst()),
            workingDirectory: root,
            denyNetwork: denyNetwork,
            denyWritesTo: protectedRoot.map { [$0] } ?? [],
            timeoutSeconds: timeoutSeconds
        )
    }

    func buildCommand(root: URL) -> [String]? {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) else {
            return nil
        }
        return ["swift", "build", "--disable-sandbox", "--disable-automatic-resolution"]
    }

    func commandRecord(
        _ phase: ReviewExecutionPhase,
        _ command: [String],
        _ result: VerificationProcessResult
    ) -> ReviewCommandRecord {
        ReviewCommandRecord(
            phase: phase, argv: command, exitCode: result.exitCode,
            timedOut: result.timedOut, durationSeconds: result.durationSeconds,
            output: result.output
        )
    }

    func encodedOutputs(_ values: [String: String]) -> [ReviewExecutionOutput] {
        values.keys.sorted().map { ReviewExecutionOutput(sha256: $0, content: values[$0] ?? "") }
    }

    func mutationID(_ candidate: Candidate) -> String {
        SHA256Digest.hexDigest(
            "\(candidate.path)|\(candidate.startOffset)|\(candidate.operatorID)|\(candidate.replacement)"
        )
    }

    func generatedLineageLimitations(_ request: TestChallengeRequest) -> [String] {
        guard request.testMode == .selected, let specification = request.specification else { return [] }
        var values: [String] = []
        for evidence in specification.requiredEvidence ?? [] {
            let leaf = evidence.selector.split(separator: "/").last.map(String.init) ?? evidence.selector
            let testPaths = Set(request.review.declarations.compactMap { ($0.after ?? $0.before) }.filter {
                $0.qualifiedName == leaf || $0.qualifiedName.hasSuffix(".\(leaf)") || $0.qualifiedName.hasSuffix("/\(leaf)")
            }.map(\.path))
            for artifact in request.review.linkedArtifacts where artifact.kind == "transformation-plan" {
                let paths = Set(artifact.affectedPaths)
                if !testPaths.intersection(paths).isEmpty,
                   paths.contains(where: { !$0.hasPrefix("Tests/") }) {
                    values.append(
                        "Evidence \(evidence.id) selects a test generated from the same validated transformation lineage as production source; the execution is accepted but is not independent product-behaviour proof."
                    )
                }
            }
        }
        return Array(Set(values)).sorted()
    }

    func requirementResults(
        specification: FeatureSpecification?,
        controls: [(BoundTestCommand, VerificationProcessResult)]
    ) -> [ReviewRequirementResult] {
        guard let specification else { return [] }
        var results = specification.requirements.map { requirement in
            let declared = (specification.requiredEvidence ?? []).filter {
                $0.requirement == requirement.id
            }.sorted { $0.id < $1.id }
            let accepted: [ReviewAcceptedEvidence] = declared.compactMap { evidence in
                guard let execution = controls.first(where: { $0.0.evidence?.id == evidence.id }),
                      execution.1.exitCode == 0 else { return nil }
                return ReviewAcceptedEvidence(
                    evidenceID: evidence.id, runnerID: evidence.runner,
                    selector: evidence.selector,
                    observation: "The typed test runner exited successfully against the exact candidate snapshot.",
                    command: commandRecord(.control, execution.0.argv, execution.1)
                )
            }
            let outcome: ReviewRequirementResult.Outcome
            if declared.isEmpty { outcome = .unproven }
            else if accepted.count == declared.count { outcome = .satisfied }
            else if declared.contains(where: { evidence in
                guard let execution = controls.first(where: { $0.0.evidence?.id == evidence.id }) else {
                    return true
                }
                return execution.1.timedOut || execution.1.exitCode == -1
            }) { outcome = .unassessable }
            else { outcome = .violated }
            return ReviewRequirementResult(
                id: requirement.id, description: requirement.description,
                outcome: outcome,
                evidence: declared.isEmpty
                    ? ["No selected evidence was declared."]
                    : declared.map { item in
                        accepted.contains(where: { $0.evidenceID == item.id })
                            ? "Evidence \(item.id) passed using selector \(item.selector)."
                            : "Evidence \(item.id) did not produce its required observation."
                    },
                acceptedEvidence: accepted
            )
        }
        for constraint in specification.constraints where constraint.kind == .requiredEvidence {
            guard let evidenceID = constraint.evidence,
                  let declared = specification.requiredEvidence?.first(where: { $0.id == evidenceID }) else {
                results.append(ReviewRequirementResult(
                    id: constraint.id, description: "Required evidence constraint",
                    outcome: .unassessable, evidence: ["The referenced evidence is unavailable."]
                ))
                continue
            }
            let execution = controls.first { $0.0.evidence?.id == evidenceID }
            let accepted = execution.flatMap { value -> ReviewAcceptedEvidence? in
                guard value.1.exitCode == 0 else { return nil }
                return ReviewAcceptedEvidence(
                    evidenceID: evidenceID, runnerID: declared.runner,
                    selector: declared.selector,
                    observation: "The typed test runner exited successfully against the exact candidate snapshot.",
                    command: commandRecord(.control, value.0.argv, value.1)
                )
            }
            let outcome: ReviewRequirementResult.Outcome
            if let execution, execution.1.timedOut || execution.1.exitCode == -1 {
                outcome = .unassessable
            } else {
                outcome = accepted == nil ? .violated : .satisfied
            }
            results.append(ReviewRequirementResult(
                id: constraint.id, description: "Required evidence constraint",
                outcome: outcome,
                evidence: [accepted == nil
                    ? "Evidence \(evidenceID) did not produce its required observation."
                    : "Evidence \(evidenceID) produced its required observation."],
                acceptedEvidence: accepted.map { [$0] } ?? []
            ))
        }
        return results
    }

    func excerpt(_ output: String) -> String {
        let normalized = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(normalized.suffix(2_000))
    }

    func documentIdentity<T: Encodable>(_ value: T?) -> String {
        guard let value else { return SHA256Digest.hexDigest("none") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256Digest.hexDigest((try? encoder.encode(value)) ?? Data())
    }

    func testScopeIdentity(_ request: TestChallengeRequest) -> String {
        var components = [
            "mode|\(request.testMode.rawValue)",
            "timeout|\(request.timeoutSeconds)",
            "network|\(request.allowNetworkPackageResolution)",
        ]
        if request.testMode == .selected {
            for evidence in (request.specification?.requiredEvidence ?? []).sorted(by: { $0.id < $1.id }) {
                let runner = request.policy?.testRunners.first { $0.id == evidence.runner }
                components.append(
                    "evidence|\(evidence.id)|\(evidence.requirement)|\(evidence.runner)|\(evidence.selector)|\(documentIdentity(runner))"
                )
            }
        } else if let runner = request.policy?.testRunners.first {
            components.append("runner|\(documentIdentity(runner))")
        } else {
            components.append("runner|swiftpm-default")
        }
        return SHA256Digest.hexDigest(components.joined(separator: "\n"))
    }
}

struct MutationShapeSite {
    let operatorID: String
    let startOffset: Int
    let endOffset: Int
    let original: String
    let replacement: String
}

struct MutationPhaseObservation: Equatable {
    let exitCode: Int32
    let timedOut: Bool
}

enum MutationOutcomeClassifier {
    /// Returns nil only when parsing and building succeeded but tests have not
    /// run yet. This keeps compiler failures out of the killed count.
    static func outcome(
        parseFailed: Bool,
        build: MutationPhaseObservation?,
        tests: [MutationPhaseObservation]?
    ) -> ReviewMutationOutcome? {
        if parseFailed { return .invalid }
        guard let build else { return nil }
        if build.timedOut { return .timedOut }
        if build.exitCode != 0 { return .invalid }
        guard let tests else { return nil }
        if tests.contains(where: \.timedOut) { return .timedOut }
        if tests.contains(where: { $0.exitCode != 0 }) { return .killed }
        return tests.isEmpty ? .unassessable : .survived
    }
}

/// Collects only explicitly supported SwiftSyntax shapes. There is deliberately
/// no source-text or regular-expression fallback for structural operators.
final class MutationShapeCollector: SyntaxVisitor {
    let selectedOperators: Set<String>
    var sites: [MutationShapeSite] = []

    init(selectedOperators: Set<String>) {
        self.selectedOperators = selectedOperators
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: BooleanLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard selectedOperators.contains("boolean-literal") else { return .visitChildren }
        let original = node.literal.text
        guard original == "true" || original == "false" else { return .visitChildren }
        append("boolean-literal", syntax: Syntax(node), replacement: original == "true" ? "false" : "true")
        return .skipChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if selectedOperators.contains("comparison-boundary"),
           let binary = node.operator.as(BinaryOperatorExprSyntax.self) {
            let token = binary.operator
            let replacement: String?
            switch token.text {
            case ">": replacement = ">="
            case ">=": replacement = ">"
            case "<": replacement = "<="
            case "<=": replacement = "<"
            default: replacement = nil
            }
            if let replacement {
                append("comparison-boundary", syntax: Syntax(token), replacement: replacement)
            }
        }
        if selectedOperators.contains("state-transition"),
           node.operator.as(AssignmentExprSyntax.self) != nil,
           isStandaloneExpression(Syntax(node)) {
            append("state-transition", syntax: Syntax(node), replacement: "()")
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        if selectedOperators.contains("comparison-boundary") {
            for element in elements {
                guard let binary = element.as(BinaryOperatorExprSyntax.self) else { continue }
                let replacement: String?
                switch binary.operator.text {
                case ">": replacement = ">="
                case ">=": replacement = ">"
                case "<": replacement = "<="
                case "<=": replacement = "<"
                default: replacement = nil
                }
                if let replacement {
                    append("comparison-boundary", syntax: Syntax(binary.operator), replacement: replacement)
                }
            }
        }
        if selectedOperators.contains("state-transition"),
           elements.contains(where: { $0.is(AssignmentExprSyntax.self) }),
           isStandaloneExpression(Syntax(node)) {
            append("state-transition", syntax: Syntax(node), replacement: "()")
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard selectedOperators.contains("emitted-event"),
              isStandaloneExpression(Syntax(node)) else { return .visitChildren }
        let callee = node.calledExpression.trimmedDescription
        let leaf = callee.split(separator: ".").last.map(String.init) ?? callee
        guard ["emit", "send", "yield"].contains(leaf) else { return .visitChildren }
        append("emitted-event", syntax: Syntax(node), replacement: "()")
        return .skipChildren
    }

    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        guard let expression = node.expression else { return .visitChildren }
        if selectedOperators.contains("empty-collection-return"),
           let array = expression.as(ArrayExprSyntax.self), !array.elements.isEmpty {
            append("empty-collection-return", syntax: Syntax(expression), replacement: "[]")
            return .skipChildren
        }
        if selectedOperators.contains("nil-optional-return"),
           let call = expression.as(FunctionCallExprSyntax.self) {
            let callee = call.calledExpression.trimmedDescription
            if callee == "Optional.some" || callee == ".some" || callee.hasSuffix(".some") {
                append("nil-optional-return", syntax: Syntax(expression), replacement: "nil")
                return .skipChildren
            }
        }
        return .visitChildren
    }

    private func isStandaloneExpression(_ syntax: Syntax) -> Bool {
        var current = syntax.parent
        while let value = current {
            if value.is(CodeBlockItemSyntax.self) { return true }
            if value.is(ReturnStmtSyntax.self) || value.is(ConditionElementSyntax.self) ||
                value.is(FunctionCallExprSyntax.self) || value.is(InfixOperatorExprSyntax.self) {
                return false
            }
            current = value.parent
        }
        return false
    }

    private func append(_ operatorID: String, syntax: Syntax, replacement: String) {
        let start = syntax.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = syntax.endPositionBeforeTrailingTrivia.utf8Offset
        sites.append(MutationShapeSite(
            operatorID: operatorID, startOffset: start, endOffset: end,
            original: syntax.trimmedDescription, replacement: replacement
        ))
    }
}
