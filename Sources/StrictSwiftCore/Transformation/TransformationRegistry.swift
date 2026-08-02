import Foundation

public enum TransformationRegistryError: Error, LocalizedError, Equatable {
    case invalidIdentifier(String)
    case invalidVersion(String)
    case duplicateRecipe(String)

    public var errorDescription: String? {
        switch self {
        case .invalidIdentifier(let id): return "Recipe ID '\(id)' must use lowercase kebab-case."
        case .invalidVersion(let id): return "Recipe '\(id)' must have a positive version."
        case .duplicateRecipe(let id): return "Recipe '\(id)' is registered more than once."
        }
    }
}

public struct TransformationDraftOperation: Sendable {
    public let kind: TransformationOperationKind
    public let path: String
    public let expectedSHA256: String?
    public let newContent: String?
    public let affectedSymbols: [String]

    public init(
        kind: TransformationOperationKind,
        path: String,
        expectedSHA256: String? = nil,
        newContent: String? = nil,
        affectedSymbols: [String] = []
    ) {
        self.kind = kind
        self.path = path
        self.expectedSHA256 = expectedSHA256
        self.newContent = newContent
        self.affectedSymbols = affectedSymbols.sorted()
    }
}

public struct TransformationDraft: Sendable {
    public let assessment: TransformationAssessment
    public let ownership: SourceOwnershipMode
    public let operations: [TransformationDraftOperation]
    public let decisions: [TransformationDecisionRequest]
    public let approvals: [TransformationApprovalRequirement]
    public let manualExtensionPoints: [String]
    public let warnings: [String]
    public let blockers: [String]
    public let gaps: [TransformationGap]
    public let introducedTypes: Int
    public let introducedProtocols: Int

    public init(
        assessment: TransformationAssessment,
        ownership: SourceOwnershipMode,
        operations: [TransformationDraftOperation],
        decisions: [TransformationDecisionRequest] = [],
        approvals: [TransformationApprovalRequirement] = [],
        manualExtensionPoints: [String] = [],
        warnings: [String] = [],
        blockers: [String] = [],
        gaps: [TransformationGap] = [],
        introducedTypes: Int = 0,
        introducedProtocols: Int = 0
    ) {
        self.assessment = assessment
        self.ownership = ownership
        self.operations = operations
        self.decisions = decisions
        self.approvals = approvals
        self.manualExtensionPoints = manualExtensionPoints
        self.warnings = warnings
        self.blockers = blockers
        self.gaps = gaps
        self.introducedTypes = introducedTypes
        self.introducedProtocols = introducedProtocols
    }
}

public protocol TransformationRecipe: Sendable {
    var descriptor: TransformationDescriptor { get }
    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft
    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification
}

public struct TransformationRecipeVerification: Sendable {
    public let checks: [TransformationCheck]
    public let failed: Bool

    public init(checks: [TransformationCheck] = [], failed: Bool = false) {
        self.checks = checks
        self.failed = failed
    }
}

public extension TransformationRecipe {
    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        TransformationRecipeVerification()
    }
}

public struct TransformationRegistry: Sendable {
    public let descriptors: [TransformationDescriptor]
    private let recipesByID: [String: any TransformationRecipe]

    public init(recipes: [any TransformationRecipe]) throws {
        var byID: [String: any TransformationRecipe] = [:]
        for recipe in recipes {
            let descriptor = recipe.descriptor
            guard Self.isKebabCase(descriptor.id) else {
                throw TransformationRegistryError.invalidIdentifier(descriptor.id)
            }
            guard descriptor.version > 0 else {
                throw TransformationRegistryError.invalidVersion(descriptor.id)
            }
            guard byID[descriptor.versionedID] == nil else {
                throw TransformationRegistryError.duplicateRecipe(descriptor.versionedID)
            }
            byID[descriptor.versionedID] = recipe
        }
        self.recipesByID = byID
        self.descriptors = recipes.map(\.descriptor).sorted { $0.versionedID < $1.versionedID }
    }

    public func descriptor(for versionedID: String) -> TransformationDescriptor? {
        descriptors.first { $0.versionedID == versionedID || $0.compatibilityAliases.contains(versionedID) }
    }

    func recipe(for versionedID: String) -> (any TransformationRecipe)? {
        if let recipe = recipesByID[versionedID] { return recipe }
        guard let descriptor = descriptor(for: versionedID) else { return nil }
        return recipesByID[descriptor.versionedID]
    }

    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256Digest.hexDigest((try? encoder.encode(descriptors)) ?? Data())
    }

    public var markdownReference: String {
        var lines = [
            "# SwiftAssist Transformation Recipe Registry",
            "",
            "Generated from the executable registry. Do not edit by hand.",
            "",
            "| Recipe | Class | Default | Ownership | Change contract |",
            "| --- | --- | --- | --- | --- |",
        ]
        lines.append(contentsOf: descriptors.map {
            let cells = [
                "`\($0.versionedID)`", "`\($0.transformationClass.rawValue)`",
                "`\($0.defaultAssessment.rawValue)`",
                $0.supportedOwnershipModes.map(\.rawValue).sorted().joined(separator: ", "),
                "`\($0.verificationContract.changeContract.rawValue)`",
            ]
            return "| \(cells.joined(separator: " | ")) |"
        })
        for descriptor in descriptors {
            lines += [
                "", "## `\(descriptor.versionedID)`", "", descriptor.summary, "",
                "```yaml", descriptor.intentExample, "```",
            ]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static let builtIn = TransformationRegistry(
        knownValidRecipes: [
            RecompositionTransformationRecipe(),
            DeriveTestDoubleRecipe(),
            AddEnumCaseRecipe(),
            AddStoredPropertyRecipe(),
            ActorBackedRepositoryRecipe(),
            StateMachineRecipe(),
            PropagateDependencyRecipe(),
            DeriveRepresentationAdapterRecipe(),
            ScaffoldSwiftUIFeatureRecipe(),
            EvolveCodableModelRecipe(),
            AddAppIntentRecipe(),
            AddNavigationDestinationRecipe(),
            ScaffoldDeclarativeRecipeRecipe(),
            SemanticEvidenceMilestoneRecipe.callbackToAsync,
            SemanticEvidenceMilestoneRecipe.taskOwnership,
            SemanticEvidenceMilestoneRecipe.actorReentrancy,
            SemanticEvidenceMilestoneRecipe.concurrencyContract,
            SemanticEvidenceMilestoneRecipe.swiftUIOwnership,
            SemanticEvidenceMilestoneRecipe.persistenceSchema,
            SemanticEvidenceMilestoneRecipe.measuredHotPath,
        ]
    )

    public func adding(_ recipes: [any TransformationRecipe]) throws -> TransformationRegistry {
        try TransformationRegistry(recipes: Array(recipesByID.values) + recipes)
    }

    /// Loads the signed repository registry when one is present. Absence means
    /// built-ins only; an invalid or stale registry is never ignored.
    public static func discover(in projectRoot: URL) throws -> TransformationRegistry {
        try TrustedRecipeRegistryLoader.discover(in: projectRoot)
    }

    private init(knownValidRecipes recipes: [any TransformationRecipe]) {
        var byID: [String: any TransformationRecipe] = [:]
        for recipe in recipes {
            byID[recipe.descriptor.versionedID] = recipe
        }
        recipesByID = byID
        descriptors = recipes.map(\.descriptor).sorted { $0.versionedID < $1.versionedID }
    }

    private static func isKebabCase(_ value: String) -> Bool {
        guard !value.isEmpty,
              value.first?.isLowercase == true,
              value.last?.isLetter == true || value.last?.isNumber == true,
              !value.contains("--") else { return false }
        return value.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
    }
}
