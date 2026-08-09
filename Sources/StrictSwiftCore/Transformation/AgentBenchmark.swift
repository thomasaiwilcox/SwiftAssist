import Foundation

public enum AgentBenchmarkMethod: String, Codable, Sendable {
    case baseline
    case swiftAssist = "swiftassist"
}

public struct AgentBenchmarkMetrics: Codable, Hashable, Sendable {
    public let uncachedInputTokens: Int
    public let cachedInputTokens: Int
    public let outputTokens: Int
    public let reasoningTokens: Int
    public let agentTurns: Int
    public let toolCalls: Int
    public let agentVisibleSourceBytes: Int
    public let filesOpened: Int
    public let compileAttempts: Int
    public let compileRepairTurns: Int
    public let elapsedValidationMilliseconds: Int
    public let acceptedChangedLines: Int
    public let reviewCorrections: Int
    public let laterDefects: Int

    public init(
        uncachedInputTokens: Int,
        cachedInputTokens: Int,
        outputTokens: Int,
        reasoningTokens: Int,
        agentTurns: Int,
        toolCalls: Int,
        agentVisibleSourceBytes: Int,
        filesOpened: Int,
        compileAttempts: Int,
        compileRepairTurns: Int,
        elapsedValidationMilliseconds: Int,
        acceptedChangedLines: Int,
        reviewCorrections: Int,
        laterDefects: Int
    ) {
        self.uncachedInputTokens = uncachedInputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.agentTurns = agentTurns
        self.toolCalls = toolCalls
        self.agentVisibleSourceBytes = agentVisibleSourceBytes
        self.filesOpened = filesOpened
        self.compileAttempts = compileAttempts
        self.compileRepairTurns = compileRepairTurns
        self.elapsedValidationMilliseconds = elapsedValidationMilliseconds
        self.acceptedChangedLines = acceptedChangedLines
        self.reviewCorrections = reviewCorrections
        self.laterDefects = laterDefects
    }

    public var totalModelTokens: Int {
        uncachedInputTokens + cachedInputTokens + outputTokens + reasoningTokens
    }

    public func validate() throws {
        let values = [
            uncachedInputTokens, cachedInputTokens, outputTokens, reasoningTokens,
            agentTurns, toolCalls, agentVisibleSourceBytes, filesOpened,
            compileAttempts, compileRepairTurns, elapsedValidationMilliseconds,
            acceptedChangedLines, reviewCorrections, laterDefects,
        ]
        guard values.allSatisfy({ $0 >= 0 }) else {
            throw TransformationError.invalidIntent("benchmark metrics must be non-negative")
        }
    }
}

public struct AgentBenchmarkRun: Codable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-agent-benchmark-run"

    public let schema: Int
    public let format: String
    public let pairID: String
    public let taskID: String
    public let method: AgentBenchmarkMethod
    public let sourceSnapshotSHA256: String
    public let model: String
    public let reasoningSetting: String
    public let metrics: AgentBenchmarkMetrics

    public init(
        pairID: String,
        taskID: String,
        method: AgentBenchmarkMethod,
        sourceSnapshotSHA256: String,
        model: String,
        reasoningSetting: String,
        metrics: AgentBenchmarkMetrics
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.pairID = pairID
        self.taskID = taskID
        self.method = method
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.model = model
        self.reasoningSetting = reasoningSetting
        self.metrics = metrics
    }

    public static func load(from url: URL) throws -> AgentBenchmarkRun {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw TransformationError.invalidIntent("agent benchmark exceeds 64 MiB")
        }
        let run = try JSONDecoder().decode(AgentBenchmarkRun.self, from: data)
        try run.validate()
        return run
    }

    public func validate() throws {
        guard schema == Self.currentSchema, format == Self.formatIdentifier else {
            throw TransformationError.invalidIntent("unsupported agent benchmark schema or format")
        }
        guard !pairID.isEmpty, !taskID.isEmpty, !model.isEmpty, !reasoningSetting.isEmpty else {
            throw TransformationError.invalidIntent("benchmark identity fields must not be empty")
        }
        guard SHA256Digest.isCanonicalHexDigest(sourceSnapshotSHA256) else {
            throw TransformationError.invalidIntent("benchmark sourceSnapshotSHA256 must be a SHA-256 digest")
        }
        try metrics.validate()
    }
}

public struct AgentBenchmarkThresholds: Codable, Hashable, Sendable {
    public let minimumVisibleByteReductionPercent: Double
    public let minimumTotalTokenReductionPercent: Double
    public let minimumCompileRepairTurnReductionPercent: Double

    public init(
        minimumVisibleByteReductionPercent: Double = 30,
        minimumTotalTokenReductionPercent: Double = 25,
        minimumCompileRepairTurnReductionPercent: Double = 50
    ) {
        self.minimumVisibleByteReductionPercent = minimumVisibleByteReductionPercent
        self.minimumTotalTokenReductionPercent = minimumTotalTokenReductionPercent
        self.minimumCompileRepairTurnReductionPercent = minimumCompileRepairTurnReductionPercent
    }
}

public struct AgentBenchmarkComparison: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let pairID: String
    public let taskID: String
    public let visibleByteReductionPercent: Double
    public let totalTokenReductionPercent: Double
    public let compileRepairTurnReductionPercent: Double
    public let reviewDefectRegression: Bool
    public let passed: Bool
    public let failedGates: [String]
}

public enum AgentBenchmarkComparator {
    public static func compare(
        baseline: AgentBenchmarkRun,
        assisted: AgentBenchmarkRun,
        thresholds: AgentBenchmarkThresholds = AgentBenchmarkThresholds()
    ) throws -> AgentBenchmarkComparison {
        try baseline.validate()
        try assisted.validate()
        guard baseline.method == .baseline, assisted.method == .swiftAssist else {
            throw TransformationError.invalidIntent("benchmark comparison requires baseline then swiftassist methods")
        }
        guard baseline.pairID == assisted.pairID,
              baseline.taskID == assisted.taskID,
              baseline.sourceSnapshotSHA256.lowercased() == assisted.sourceSnapshotSHA256.lowercased(),
              baseline.model == assisted.model,
              baseline.reasoningSetting == assisted.reasoningSetting else {
            throw TransformationError.invalidIntent("benchmark runs are not a matched pair")
        }

        let visible = reduction(from: baseline.metrics.agentVisibleSourceBytes, to: assisted.metrics.agentVisibleSourceBytes)
        let tokens = reduction(from: baseline.metrics.totalModelTokens, to: assisted.metrics.totalModelTokens)
        let repairs = reduction(from: baseline.metrics.compileRepairTurns, to: assisted.metrics.compileRepairTurns)
        let defectRegression = assisted.metrics.reviewCorrections > baseline.metrics.reviewCorrections ||
            assisted.metrics.laterDefects > baseline.metrics.laterDefects
        var failed: [String] = []
        if visible < thresholds.minimumVisibleByteReductionPercent { failed.append("agent-visible-bytes") }
        if tokens < thresholds.minimumTotalTokenReductionPercent { failed.append("total-model-tokens") }
        if baseline.metrics.compileRepairTurns > 0,
           repairs < thresholds.minimumCompileRepairTurnReductionPercent {
            failed.append("compile-repair-turns")
        }
        if defectRegression { failed.append("review-defect-regression") }
        return AgentBenchmarkComparison(
            schemaVersion: 1,
            format: "swiftassist-agent-benchmark-comparison",
            pairID: baseline.pairID,
            taskID: baseline.taskID,
            visibleByteReductionPercent: visible,
            totalTokenReductionPercent: tokens,
            compileRepairTurnReductionPercent: repairs,
            reviewDefectRegression: defectRegression,
            passed: failed.isEmpty,
            failedGates: failed
        )
    }

    private static func reduction(from baseline: Int, to assisted: Int) -> Double {
        guard baseline > 0 else { return assisted == 0 ? 100 : 0 }
        return (1 - Double(assisted) / Double(baseline)) * 100
    }
}
