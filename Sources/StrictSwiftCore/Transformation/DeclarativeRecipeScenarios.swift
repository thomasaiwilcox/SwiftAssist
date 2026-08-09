import Foundation

public enum DeclarativeRecipeScenarioKind: String, Codable, CaseIterable, Hashable, Sendable {
    case success
    case refusal
}

public struct DeclarativeRecipeScenarioCase: Codable, Hashable, Sendable {
    public let id: String
    public let kind: DeclarativeRecipeScenarioKind
    public let fixturePath: String
    public let intentPath: String
    public let expectedAssessment: TransformationAssessment
    public let expectedOperationPaths: [String]
    public let expectedGapCategories: [TransformationGapCategory]

    public init(
        id: String,
        kind: DeclarativeRecipeScenarioKind,
        fixturePath: String,
        intentPath: String,
        expectedAssessment: TransformationAssessment,
        expectedOperationPaths: [String],
        expectedGapCategories: [TransformationGapCategory] = []
    ) {
        self.id = id
        self.kind = kind
        self.fixturePath = fixturePath
        self.intentPath = intentPath
        self.expectedAssessment = expectedAssessment
        self.expectedOperationPaths = expectedOperationPaths.sorted()
        self.expectedGapCategories = expectedGapCategories.sorted { $0.rawValue < $1.rawValue }
    }
}

public struct DeclarativeRecipeScenarioSet: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-declarative-recipe-scenarios"

    public let schema: Int
    public let format: String
    public let recipe: String
    public let cases: [DeclarativeRecipeScenarioCase]

    public init(recipe: String, cases: [DeclarativeRecipeScenarioCase]) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.recipe = recipe
        self.cases = cases.sorted { $0.id < $1.id }
    }

    public static func load(from url: URL) throws -> DeclarativeRecipeScenarioSet {
        let (value, _): (DeclarativeRecipeScenarioSet, Data) = try TrustedJSON.load(from: url)
        guard value.schema == currentSchema, value.format == formatIdentifier,
              Set(value.cases.map(\.id)).count == value.cases.count,
              value.cases == value.cases.sorted(by: { $0.id < $1.id }),
              value.cases.contains(where: { $0.kind == .success }),
              value.cases.contains(where: { $0.kind == .refusal }) else {
            throw DeclarativeRecipeError.invalidScenario(
                "scenario set requires unique cases and at least one success and refusal"
            )
        }
        for scenario in value.cases {
            try TransformationPathValidator.validate(scenario.fixturePath)
            try TransformationPathValidator.validate(scenario.intentPath)
            guard !scenario.id.isEmpty else {
                throw DeclarativeRecipeError.invalidScenario("case ID is empty")
            }
            if scenario.kind == .success, scenario.expectedOperationPaths.isEmpty {
                throw DeclarativeRecipeError.invalidScenario("success cases must expect an operation")
            }
            guard scenario.expectedOperationPaths == scenario.expectedOperationPaths.sorted(),
                  scenario.expectedGapCategories == scenario.expectedGapCategories.sorted(by: { $0.rawValue < $1.rawValue }),
                  Set(scenario.expectedOperationPaths).count == scenario.expectedOperationPaths.count,
                  Set(scenario.expectedGapCategories).count == scenario.expectedGapCategories.count else {
                throw DeclarativeRecipeError.invalidScenario("case arrays must be unique and canonically ordered")
            }
            for path in scenario.expectedOperationPaths {
                try TransformationPathValidator.validate(path)
            }
        }
        return value
    }
}

public enum DeclarativeRecipeScenarioBundle {
    public static func sha256(at directory: URL) throws -> String {
        let root = directory.standardizedFileURL
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            throw DeclarativeRecipeError.invalidScenario("scenario directory cannot be enumerated")
        }
        var identities: [String] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw DeclarativeRecipeError.invalidScenario("scenario bundle contains a symlink")
            }
            guard values.isRegularFile == true else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
            try TransformationPathValidator.validate(relative)
            let data: Data
            do {
                data = try BoundedFileReader.read(from: url, maximumBytes: 1_000_000)
            } catch BoundedFileReadError.exceedsMaximumBytes {
                throw DeclarativeRecipeError.invalidScenario("scenario artifact exceeds 1 MB")
            } catch let error as BoundedFileReadError {
                throw DeclarativeRecipeError.invalidScenario(error.localizedDescription)
            }
            identities.append("\(relative)\t\(SHA256Digest.hexDigest(data))")
        }
        guard !identities.isEmpty, identities.count <= 256 else {
            throw DeclarativeRecipeError.invalidScenario("scenario bundle must contain 1...256 files")
        }
        return SHA256Digest.hexDigest(identities.sorted().joined(separator: "\n"))
    }
}

public enum DeclarativeRecipeAcceptance {
    public static func validate(
        packageURL: URL,
        manifest: DeclarativeRecipeManifest,
        registry: TransformationRegistry = .builtIn
    ) async throws -> String {
        let scenariosURL = packageURL.appendingPathComponent("Scenarios")
        let bundleSHA256 = try DeclarativeRecipeScenarioBundle.sha256(at: scenariosURL)
        let set = try DeclarativeRecipeScenarioSet.load(
            from: scenariosURL.appendingPathComponent("scenario-set.json")
        )
        guard set.recipe == manifest.descriptor.versionedID else {
            throw DeclarativeRecipeError.invalidScenario("scenario recipe does not match manifest")
        }
        let recipe = try DeclarativeRecipe(manifest: manifest)
        let candidateRegistry = try registry.adding([recipe])
        for scenario in set.cases {
            try await validate(
                scenario,
                scenariosURL: scenariosURL,
                recipe: manifest.descriptor.versionedID,
                registry: candidateRegistry
            )
        }
        return bundleSHA256
    }

    private static func validate(
        _ scenario: DeclarativeRecipeScenarioCase,
        scenariosURL: URL,
        recipe: String,
        registry: TransformationRegistry
    ) async throws {
        let fixture = scenariosURL.appendingPathComponent(scenario.fixturePath).standardizedFileURL
        let intent = scenariosURL.appendingPathComponent(scenario.intentPath).standardizedFileURL
        for value in [fixture, intent] {
            guard value.path.hasPrefix(scenariosURL.standardizedFileURL.path + "/") else {
                throw DeclarativeRecipeError.invalidScenario("scenario path escapes its bundle")
            }
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-external-scenario-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: fixture, to: directory)
        let planURL = directory.appendingPathComponent(".swiftassist/run/plan.json")
        let engine = TransformationEngine(registry: registry)
        let (plan, _) = try await engine.plan(
            intentURL: intent,
            projectRoot: directory,
            outputPlanURL: planURL
        )
        let actualGapCategories = (plan.gaps ?? []).map(\.category).sorted {
            $0.rawValue < $1.rawValue
        }
        guard plan.recipe == recipe,
              plan.assessment == scenario.expectedAssessment,
              plan.operations.map(\.path).sorted() == scenario.expectedOperationPaths,
              actualGapCategories == scenario.expectedGapCategories else {
            throw DeclarativeRecipeError.invalidScenario(
                "case '\(scenario.id)' produced a different assessment, operation set, or gap set"
            )
        }
        switch scenario.kind {
        case .success:
            let proof = try await engine.verifyAndApply(
                planURL: planURL,
                projectRoot: directory,
                approvals: [],
                approvalProvenance: [:]
            )
            guard proof.status == .passed else {
                throw DeclarativeRecipeError.invalidScenario("case '\(scenario.id)' did not verify")
            }
            let idempotenceURL = directory.appendingPathComponent(".swiftassist/idempotence/plan.json")
            let (second, _) = try await engine.plan(
                intentURL: intent,
                projectRoot: directory,
                outputPlanURL: idempotenceURL
            )
            guard second.operations.isEmpty, second.blockers.isEmpty else {
                throw DeclarativeRecipeError.invalidScenario("case '\(scenario.id)' is not idempotent")
            }
        case .refusal:
            guard plan.operations.isEmpty, !plan.gapPackets.isEmpty else {
                throw DeclarativeRecipeError.invalidScenario("refusal case '\(scenario.id)' did not refuse with a typed gap")
            }
        }
    }
}
