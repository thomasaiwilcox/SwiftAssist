import Foundation

public struct RuntimeMemoryScenarioIdentity: Codable, Hashable, Sendable {
    public let id: String
    public let version: Int
    public let fixtureSHA256: String
    public let sourceSnapshotSHA256: String
    public let buildArtifactSHA256: String
    public let configuration: String
    public let operatingSystem: String
    public let architecture: String
    public let deviceClass: String
    public let launchState: String
    public let cacheState: String
    public let warmupIterations: Int
    public let measuredIterations: Int

    public init(
        id: String,
        version: Int,
        fixtureSHA256: String,
        sourceSnapshotSHA256: String,
        buildArtifactSHA256: String,
        configuration: String,
        operatingSystem: String,
        architecture: String,
        deviceClass: String,
        launchState: String,
        cacheState: String,
        warmupIterations: Int,
        measuredIterations: Int
    ) {
        self.id = id
        self.version = version
        self.fixtureSHA256 = fixtureSHA256
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.buildArtifactSHA256 = buildArtifactSHA256
        self.configuration = configuration
        self.operatingSystem = operatingSystem
        self.architecture = architecture
        self.deviceClass = deviceClass
        self.launchState = launchState
        self.cacheState = cacheState
        self.warmupIterations = warmupIterations
        self.measuredIterations = measuredIterations
    }
}

public struct RuntimeMemoryMetricSummary: Codable, Hashable, Sendable {
    public let statistic: RuntimeMemoryStatistic
    public let value: Double

    public init(statistic: RuntimeMemoryStatistic, value: Double) {
        self.statistic = statistic
        self.value = value
    }
}

public struct RuntimeMemoryMetric: Codable, Hashable, Sendable {
    public let id: String
    public let unit: String
    public let signpostInterval: String?
    public let samples: [Double]
    public let summary: RuntimeMemoryMetricSummary

    public init(
        id: String,
        unit: String,
        signpostInterval: String? = nil,
        samples: [Double],
        summary: RuntimeMemoryMetricSummary
    ) {
        self.id = id
        self.unit = unit
        self.signpostInterval = signpostInterval
        self.samples = samples
        self.summary = summary
    }
}

public struct RuntimeRetainedRootObservation: Codable, Hashable, Sendable {
    public let id: String
    public let typeNameSHA256: String
    public let allocationSiteIdentity: String?
    public let rootKind: String
    public let retainedBytes: Int?

    public init(
        id: String,
        typeNameSHA256: String,
        allocationSiteIdentity: String? = nil,
        rootKind: String,
        retainedBytes: Int? = nil
    ) {
        self.id = id
        self.typeNameSHA256 = typeNameSHA256
        self.allocationSiteIdentity = allocationSiteIdentity
        self.rootKind = rootKind
        self.retainedBytes = retainedBytes
    }
}

public struct RuntimeMemoryOutcome: Codable, Hashable, Sendable {
    public let completed: Bool
    public let memoryPressureEvents: Int
    public let processTerminated: Bool
    public let backgroundWorkCompleted: Bool?

    public init(
        completed: Bool,
        memoryPressureEvents: Int,
        processTerminated: Bool,
        backgroundWorkCompleted: Bool? = nil
    ) {
        self.completed = completed
        self.memoryPressureEvents = memoryPressureEvents
        self.processTerminated = processTerminated
        self.backgroundWorkCompleted = backgroundWorkCompleted
    }
}

public struct RuntimeMemoryRawArtifact: Codable, Hashable, Sendable {
    public let kind: String
    public let sha256: String

    public init(kind: String, sha256: String) {
        self.kind = kind
        self.sha256 = sha256
    }
}

public struct RuntimeMemoryPrivacyDeclaration: Codable, Hashable, Sendable {
    public let redacted: Bool
    public let containsUserData: Bool
    public let containsRawMemoryAddresses: Bool
    public let containsEnvironmentDump: Bool

    public init(
        redacted: Bool,
        containsUserData: Bool,
        containsRawMemoryAddresses: Bool,
        containsEnvironmentDump: Bool
    ) {
        self.redacted = redacted
        self.containsUserData = containsUserData
        self.containsRawMemoryAddresses = containsRawMemoryAddresses
        self.containsEnvironmentDump = containsEnvironmentDump
    }
}

public struct RuntimeMemoryEvidenceManifest: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-runtime-memory-evidence"

    public let schema: Int
    public let format: String
    public let producer: String
    public let producerVersion: String
    public let scenario: RuntimeMemoryScenarioIdentity
    public let metrics: [RuntimeMemoryMetric]
    public let retainedRoots: [RuntimeRetainedRootObservation]
    public let outcome: RuntimeMemoryOutcome
    public let rawArtifacts: [RuntimeMemoryRawArtifact]
    public let privacy: RuntimeMemoryPrivacyDeclaration

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        producerVersion: String,
        scenario: RuntimeMemoryScenarioIdentity,
        metrics: [RuntimeMemoryMetric],
        retainedRoots: [RuntimeRetainedRootObservation] = [],
        outcome: RuntimeMemoryOutcome,
        rawArtifacts: [RuntimeMemoryRawArtifact],
        privacy: RuntimeMemoryPrivacyDeclaration
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.producerVersion = producerVersion
        self.scenario = scenario
        self.metrics = metrics
        self.retainedRoots = retainedRoots
        self.outcome = outcome
        self.rawArtifacts = rawArtifacts
        self.privacy = privacy
    }

    private enum CodingKeys: String, CodingKey {
        case schema, format, producer, producerVersion, scenario, metrics
        case retainedRoots, outcome, rawArtifacts, privacy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schema = try container.decode(Int.self, forKey: .schema)
        format = try container.decode(String.self, forKey: .format)
        producer = try container.decode(String.self, forKey: .producer)
        producerVersion = try container.decode(String.self, forKey: .producerVersion)
        scenario = try container.decode(RuntimeMemoryScenarioIdentity.self, forKey: .scenario)
        metrics = try container.decode([RuntimeMemoryMetric].self, forKey: .metrics)
        retainedRoots = try container.decodeIfPresent(
            [RuntimeRetainedRootObservation].self,
            forKey: .retainedRoots
        ) ?? []
        outcome = try container.decode(RuntimeMemoryOutcome.self, forKey: .outcome)
        rawArtifacts = try container.decode([RuntimeMemoryRawArtifact].self, forKey: .rawArtifacts)
        privacy = try container.decode(RuntimeMemoryPrivacyDeclaration.self, forKey: .privacy)
    }
}

public enum RuntimeMemoryEvidenceError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidJSON(String)
    case unsupportedSchema(Int)
    case invalidFormat(String)
    case invalidManifest(String)
    case sourceSnapshotMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            "Runtime-memory evidence could not be read at '\(path)'."
        case .invalidJSON(let detail):
            "Invalid runtime-memory evidence JSON: \(detail)"
        case .unsupportedSchema(let schema):
            "Unsupported runtime-memory evidence schema \(schema); expected schema 1."
        case .invalidFormat(let format):
            "Invalid runtime-memory evidence format '\(format)'; expected '\(RuntimeMemoryEvidenceManifest.formatIdentifier)'."
        case .invalidManifest(let detail):
            "Invalid runtime-memory evidence manifest: \(detail)"
        case .sourceSnapshotMismatch(let expected, let actual):
            "Runtime-memory source snapshot mismatch: expected \(expected), found \(actual)."
        }
    }
}

public struct RuntimeMemoryEvidenceStore: Sendable {
    public let manifest: RuntimeMemoryEvidenceManifest
    public let manifestSHA256: String

    private let metricsByID: [String: RuntimeMemoryMetric]

    public static func load(
        from url: URL,
        expectedSourceSnapshotSHA256: String? = nil
    ) throws -> RuntimeMemoryEvidenceStore {
        let data: Data
        do {
            data = try BoundedFileReader.read(from: url, maximumBytes: 32 * 1_024 * 1_024)
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw RuntimeMemoryEvidenceError.invalidManifest("manifest exceeds 32 MiB")
        } catch {
            throw RuntimeMemoryEvidenceError.unreadable(url.path)
        }
        try validateJSONShape(data)
        let manifest: RuntimeMemoryEvidenceManifest
        do {
            manifest = try JSONDecoder().decode(RuntimeMemoryEvidenceManifest.self, from: data)
        } catch {
            throw RuntimeMemoryEvidenceError.invalidJSON(error.localizedDescription)
        }
        try validate(manifest)
        if let expectedSourceSnapshotSHA256,
           normalizedSHA256(manifest.scenario.sourceSnapshotSHA256) != expectedSourceSnapshotSHA256 {
            throw RuntimeMemoryEvidenceError.sourceSnapshotMismatch(
                expected: expectedSourceSnapshotSHA256,
                actual: normalizedSHA256(manifest.scenario.sourceSnapshotSHA256)
            )
        }
        return try RuntimeMemoryEvidenceStore(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest(data)
        )
    }

    public init(
        manifest: RuntimeMemoryEvidenceManifest,
        manifestSHA256: String
    ) throws {
        try Self.validate(manifest)
        guard Self.isSHA256Value(manifestSHA256) else {
            throw RuntimeMemoryEvidenceError.invalidManifest("manifestSHA256 must be a lowercase SHA-256 value")
        }
        self.manifest = manifest
        self.manifestSHA256 = manifestSHA256
        metricsByID = Dictionary(uniqueKeysWithValues: manifest.metrics.map { ($0.id, $0) })
    }

    public func metric(id: String) -> RuntimeMemoryMetric? {
        metricsByID[id]
    }

    public var workspaceOverlay: WorkspaceEvidenceOverlay {
        WorkspaceEvidenceOverlay(
            capabilityStatuses: [
                WorkspaceCapabilityStatus(
                    capability: .runtimeMemory,
                    availability: manifest.outcome.completed ? .available : .degraded,
                    provenance: .runtimeMemory,
                    authoritative: false,
                    detail: "Scenario-bound runtime observations are available for '\(manifest.scenario.id)'; they are not universal program facts."
                ),
            ],
            supportingArtifactSHA256: [manifestSHA256]
        )
    }

    public static func validate(_ manifest: RuntimeMemoryEvidenceManifest) throws {
        try validateManifestIdentityAndScenario(manifest)
        try validateMetrics(
            manifest.metrics,
            measuredIterations: manifest.scenario.measuredIterations
        )
        try validateRetainedRoots(manifest.retainedRoots)
        try validateExecutionEnvelope(
            outcome: manifest.outcome,
            rawArtifacts: manifest.rawArtifacts,
            privacy: manifest.privacy
        )
    }

    private static func validateManifestIdentityAndScenario(
        _ manifest: RuntimeMemoryEvidenceManifest
    ) throws {
        guard manifest.schema == RuntimeMemoryEvidenceManifest.currentSchemaVersion else {
            throw RuntimeMemoryEvidenceError.unsupportedSchema(manifest.schema)
        }
        guard manifest.format == RuntimeMemoryEvidenceManifest.formatIdentifier else {
            throw RuntimeMemoryEvidenceError.invalidFormat(manifest.format)
        }
        for (name, value) in [
            ("producer", manifest.producer), ("producerVersion", manifest.producerVersion),
            ("scenario.id", manifest.scenario.id), ("configuration", manifest.scenario.configuration),
            ("operatingSystem", manifest.scenario.operatingSystem),
            ("architecture", manifest.scenario.architecture), ("deviceClass", manifest.scenario.deviceClass),
            ("launchState", manifest.scenario.launchState), ("cacheState", manifest.scenario.cacheState),
        ] {
            try bounded(value, name: name, maximum: 1_024)
        }
        let scenario = manifest.scenario
        guard scenario.version > 0, scenario.warmupIterations >= 0,
              scenario.measuredIterations > 0, scenario.measuredIterations <= 10_000 else {
            throw RuntimeMemoryEvidenceError.invalidManifest("scenario version and iteration counts are invalid")
        }
        for value in [scenario.fixtureSHA256, scenario.sourceSnapshotSHA256, scenario.buildArtifactSHA256] {
            guard isSHA256Value(value) else {
                throw RuntimeMemoryEvidenceError.invalidManifest("scenario identities must be lowercase SHA-256 values")
            }
        }
    }

    private static func validateMetrics(
        _ metrics: [RuntimeMemoryMetric],
        measuredIterations: Int
    ) throws {
        guard !metrics.isEmpty, metrics.count <= 1_024,
              Set(metrics.map(\.id)).count == metrics.count else {
            throw RuntimeMemoryEvidenceError.invalidManifest("metrics must have unique IDs within bounds")
        }
        for metric in metrics {
            try bounded(metric.id, name: "metric.id", maximum: 256)
            try bounded(metric.unit, name: "metric.unit", maximum: 64)
            if let interval = metric.signpostInterval {
                try bounded(interval, name: "metric.signpostInterval", maximum: 512)
            }
            guard metric.samples.count == measuredIterations,
                  metric.samples.allSatisfy({ $0.isFinite && $0 >= 0 }),
                  metric.summary.value.isFinite,
                  metric.summary.value >= 0 else {
                throw RuntimeMemoryEvidenceError.invalidManifest("metric '\(metric.id)' samples must be finite, non-negative, and match measuredIterations")
            }
            let expected = summary(metric.samples, statistic: metric.summary.statistic)
            let tolerance = max(1e-9, abs(expected) * 1e-12)
            guard abs(expected - metric.summary.value) <= tolerance else {
                throw RuntimeMemoryEvidenceError.invalidManifest("metric '\(metric.id)' summary does not match raw samples")
            }
        }
    }

    private static func validateRetainedRoots(
        _ retainedRoots: [RuntimeRetainedRootObservation]
    ) throws {
        guard retainedRoots.count <= 10_000,
              Set(retainedRoots.map(\.id)).count == retainedRoots.count else {
            throw RuntimeMemoryEvidenceError.invalidManifest("retained-root observations must have unique bounded IDs")
        }
        for root in retainedRoots {
            try bounded(root.id, name: "retainedRoot.id", maximum: 512)
            try bounded(root.rootKind, name: "retainedRoot.rootKind", maximum: 256)
            guard isSHA256Value(root.typeNameSHA256),
                  root.retainedBytes.map({ $0 >= 0 }) != false else {
                throw RuntimeMemoryEvidenceError.invalidManifest("retained-root records require hashed types and non-negative bytes")
            }
            if let site = root.allocationSiteIdentity {
                try bounded(site, name: "retainedRoot.allocationSiteIdentity", maximum: 4_096)
            }
        }
    }

    private static func validateExecutionEnvelope(
        outcome: RuntimeMemoryOutcome,
        rawArtifacts: [RuntimeMemoryRawArtifact],
        privacy: RuntimeMemoryPrivacyDeclaration
    ) throws {
        guard outcome.memoryPressureEvents >= 0 else {
            throw RuntimeMemoryEvidenceError.invalidManifest("memoryPressureEvents must not be negative")
        }
        guard !rawArtifacts.isEmpty, rawArtifacts.count <= 1_024 else {
            throw RuntimeMemoryEvidenceError.invalidManifest("at least one bounded raw artifact identity is required")
        }
        for artifact in rawArtifacts {
            try bounded(artifact.kind, name: "rawArtifact.kind", maximum: 256)
            guard isSHA256Value(artifact.sha256) else {
                throw RuntimeMemoryEvidenceError.invalidManifest("raw artifact identities must be SHA-256 values")
            }
        }
        guard privacy.redacted,
              !privacy.containsUserData,
              !privacy.containsRawMemoryAddresses,
              !privacy.containsEnvironmentDump else {
            throw RuntimeMemoryEvidenceError.invalidManifest("durable runtime evidence must be redacted and contain no user data, raw addresses, or environment dump")
        }
    }

    public static func summary(
        _ samples: [Double],
        statistic: RuntimeMemoryStatistic
    ) -> Double {
        guard !samples.isEmpty else { return .nan }
        let sorted = samples.sorted()
        switch statistic {
        case .mean:
            return samples.reduce(0, +) / Double(samples.count)
        case .minimum:
            return sorted[0]
        case .maximum:
            return sorted[sorted.count - 1]
        case .median:
            let middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2)
                ? (sorted[middle - 1] + sorted[middle]) / 2
                : sorted[middle]
        case .p90:
            return percentile(sorted, percentile: 0.90)
        case .p95:
            return percentile(sorted, percentile: 0.95)
        case .p99:
            return percentile(sorted, percentile: 0.99)
        }
    }

    private static func percentile(_ sorted: [Double], percentile: Double) -> Double {
        let rank = max(1, Int(ceil(percentile * Double(sorted.count))))
        return sorted[min(sorted.count - 1, rank - 1)]
    }

    private static func validateJSONShape(_ data: Data) throws {
        let raw: Any
        do { raw = try JSONSerialization.jsonObject(with: data) }
        catch { throw RuntimeMemoryEvidenceError.invalidJSON(error.localizedDescription) }
        guard let root = raw as? [String: Any] else {
            throw RuntimeMemoryEvidenceError.invalidManifest("top-level value must be an object")
        }
        guard let schema = root["schema"] as? Int else {
            throw RuntimeMemoryEvidenceError.invalidManifest("integer schema is required")
        }
        guard schema == RuntimeMemoryEvidenceManifest.currentSchemaVersion else {
            throw RuntimeMemoryEvidenceError.unsupportedSchema(schema)
        }
        try rejectUnknown(root, allowed: ["schema", "format", "producer", "producerVersion", "scenario", "metrics", "retainedRoots", "outcome", "rawArtifacts", "privacy"], path: "manifest")
        if let scenario = root["scenario"] as? [String: Any] {
            try rejectUnknown(scenario, allowed: ["id", "version", "fixtureSHA256", "sourceSnapshotSHA256", "buildArtifactSHA256", "configuration", "operatingSystem", "architecture", "deviceClass", "launchState", "cacheState", "warmupIterations", "measuredIterations"], path: "scenario")
        }
        for (index, metric) in (root["metrics"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(metric, allowed: ["id", "unit", "signpostInterval", "samples", "summary"], path: "metrics[\(index)]")
            if let summary = metric["summary"] as? [String: Any] {
                try rejectUnknown(summary, allowed: ["statistic", "value"], path: "metrics[\(index)].summary")
            }
        }
        for (index, value) in (root["retainedRoots"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(value, allowed: ["id", "typeNameSHA256", "allocationSiteIdentity", "rootKind", "retainedBytes"], path: "retainedRoots[\(index)]")
        }
        if let outcome = root["outcome"] as? [String: Any] {
            try rejectUnknown(outcome, allowed: ["completed", "memoryPressureEvents", "processTerminated", "backgroundWorkCompleted"], path: "outcome")
        }
        for (index, value) in (root["rawArtifacts"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(value, allowed: ["kind", "sha256"], path: "rawArtifacts[\(index)]")
        }
        if let privacy = root["privacy"] as? [String: Any] {
            try rejectUnknown(privacy, allowed: ["redacted", "containsUserData", "containsRawMemoryAddresses", "containsEnvironmentDump"], path: "privacy")
        }
    }

    private static func rejectUnknown(
        _ object: [String: Any], allowed: Set<String>, path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw RuntimeMemoryEvidenceError.invalidManifest("unknown key '\(path).\(key)'")
        }
    }

    private static func bounded(_ value: String, name: String, maximum: Int) throws {
        guard !value.isEmpty, value.utf8.count <= maximum else {
            throw RuntimeMemoryEvidenceError.invalidManifest("\(name) must contain 1...\(maximum) UTF-8 bytes")
        }
    }

    private static func isSHA256Value(_ value: String) -> Bool {
        let normalized = normalizedSHA256(value)
        return normalized.count == 64 && normalized.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    private static func normalizedSHA256(_ value: String) -> String {
        value.hasPrefix("sha256:") ? String(value.dropFirst("sha256:".count)) : value
    }
}

public struct RuntimeMemoryMetricDelta: Codable, Hashable, Sendable {
    public let metricID: String
    public let unit: String
    public let statistic: RuntimeMemoryStatistic
    public let baselineValue: Double
    public let candidateValue: Double
    public let absoluteDelta: Double
    public let relativeDelta: Double?
}

public enum RuntimeMemoryComparisonOutcome: String, Codable, Sendable {
    case comparable
    case unassessable
}

public struct RuntimeMemoryComparison: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let outcome: RuntimeMemoryComparisonOutcome
    public let reason: String?
    public let metricDeltas: [RuntimeMemoryMetricDelta]

    public init(
        outcome: RuntimeMemoryComparisonOutcome,
        reason: String? = nil,
        metricDeltas: [RuntimeMemoryMetricDelta] = []
    ) {
        schemaVersion = 1
        format = "swiftassist-runtime-memory-comparison"
        self.outcome = outcome
        self.reason = reason
        self.metricDeltas = metricDeltas
    }
}

public enum RuntimeMemoryEvidenceComparator {
    public static func compare(
        baseline: RuntimeMemoryEvidenceManifest,
        candidate: RuntimeMemoryEvidenceManifest
    ) -> RuntimeMemoryComparison {
        guard baseline.producer == candidate.producer,
              baseline.producerVersion == candidate.producerVersion,
              comparisonIdentity(baseline.scenario) == comparisonIdentity(candidate.scenario) else {
            return .init(outcome: .unassessable, reason: "runtime-memory-scenario-or-environment-mismatch")
        }
        let baselineMetrics = Dictionary(uniqueKeysWithValues: baseline.metrics.map { ($0.id, $0) })
        let candidateMetrics = Dictionary(uniqueKeysWithValues: candidate.metrics.map { ($0.id, $0) })
        guard baselineMetrics.keys.sorted() == candidateMetrics.keys.sorted() else {
            return .init(outcome: .unassessable, reason: "runtime-memory-metric-scope-mismatch")
        }
        var deltas: [RuntimeMemoryMetricDelta] = []
        for id in baselineMetrics.keys.sorted() {
            guard let lhs = baselineMetrics[id], let rhs = candidateMetrics[id],
                  lhs.unit == rhs.unit,
                  lhs.summary.statistic == rhs.summary.statistic,
                  lhs.signpostInterval == rhs.signpostInterval else {
                return .init(outcome: .unassessable, reason: "runtime-memory-metric-definition-mismatch")
            }
            let absolute = rhs.summary.value - lhs.summary.value
            deltas.append(RuntimeMemoryMetricDelta(
                metricID: id,
                unit: lhs.unit,
                statistic: lhs.summary.statistic,
                baselineValue: lhs.summary.value,
                candidateValue: rhs.summary.value,
                absoluteDelta: absolute,
                relativeDelta: lhs.summary.value == 0 ? nil : absolute / lhs.summary.value
            ))
        }
        return .init(outcome: .comparable, metricDeltas: deltas)
    }

    private static func comparisonIdentity(_ value: RuntimeMemoryScenarioIdentity) -> String {
        [
            value.id, String(value.version), value.fixtureSHA256, value.configuration,
            value.operatingSystem, value.architecture, value.deviceClass,
            value.launchState, value.cacheState, String(value.warmupIterations),
            String(value.measuredIterations),
        ].joined(separator: "|")
    }
}
