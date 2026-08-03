import Foundation
import Yams

private enum OpportunityRequestKeys {
    static let observation = Set([
        "schema", "format", "id", "topic", "review", "plan", "proof", "gap",
        "taskID", "specification",
    ] + [
        "recurrenceRationale", "semanticInputs", "candidateIntentFields",
        "stableOperations", "verificationIdeas", "refusalIdeas", "possibleDestination",
        "supersedesObservationSHA256",
    ])

    static let assessment = Set([
        "schema", "format", "id", "version", "topic", "observationCoverage",
        "disposition", "transformationClass",
    ] + [
        "ownershipModes", "intentSchema", "changeContract", "architectureBudgets",
        "stableOperations", "variableInputs", "semanticDecisions", "refusalConditions",
        "verificationRequirements", "selectedExemplarSHA256", "limitations",
        "supersedesAssessmentSHA256",
    ])
}

public struct OpportunityObservationRequest: Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-opportunity-request"

    public let id: String
    public let topic: String
    public let reviewPath: String
    public let taskID: String?
    public let specificationPath: String?
    public let planPath: String?
    public let proofPath: String?
    public let category: OpportunityGapCategory
    public let attemptedRecipe: String?
    public let recipesConsidered: [String]
    public let rationale: String
    public let recurrenceRationale: String?
    public let semanticInputs: [String]
    public let candidateIntentFields: [String]
    public let stableOperations: [String]
    public let verificationIdeas: [String]
    public let refusalIdeas: [String]
    public let possibleDestination: OpportunityInstitutionalDestination
    public let supersedesObservationSHA256: [String]

    public static func load(from url: URL) throws -> OpportunityObservationRequest {
        let raw = try OpportunityDocumentCodec.loadInputMapping(from: url)
        try OpportunityDocumentCodec.rejectUnknown(
            raw,
            allowed: OpportunityRequestKeys.observation,
            context: "observation request"
        )
        try OpportunityDocumentCodec.requireIdentity(
            raw,
            schema: currentSchema,
            format: formatIdentifier
        )
        guard let id = raw["id"]?.string,
              let topic = raw["topic"]?.string,
              let review = raw["review"]?.string,
              let gapObject = raw["gap"]?.object else {
            throw OpportunityDocumentError.invalidDocument(
                "observation request requires id, topic, review, and gap"
            )
        }
        try OpportunityDocumentCodec.rejectUnknown(
            gapObject,
            allowed: ["category", "attemptedRecipe", "recipesConsidered", "rationale"],
            context: "gap"
        )
        guard let categoryValue = gapObject["category"]?.string,
              let category = OpportunityGapCategory(rawValue: categoryValue),
              let rationale = gapObject["rationale"]?.string else {
            throw OpportunityDocumentError.invalidDocument(
                "gap requires a supported category and rationale"
            )
        }
        let request = OpportunityObservationRequest(
            id: id,
            topic: topic,
            reviewPath: review,
            taskID: try OpportunityDocumentCodec.optionalString(raw["taskID"], path: "taskID"),
            specificationPath: try OpportunityDocumentCodec.optionalString(
                raw["specification"], path: "specification"
            ),
            planPath: try OpportunityDocumentCodec.optionalString(raw["plan"], path: "plan"),
            proofPath: try OpportunityDocumentCodec.optionalString(raw["proof"], path: "proof"),
            category: category,
            attemptedRecipe: try OpportunityDocumentCodec.optionalString(
                gapObject["attemptedRecipe"], path: "gap.attemptedRecipe"
            ),
            recipesConsidered: try OpportunityDocumentCodec.strings(
                gapObject["recipesConsidered"], path: "gap.recipesConsidered"
            ),
            rationale: rationale,
            recurrenceRationale: try OpportunityDocumentCodec.optionalString(
                raw["recurrenceRationale"], path: "recurrenceRationale"
            ),
            semanticInputs: try OpportunityDocumentCodec.strings(
                raw["semanticInputs"], path: "semanticInputs"
            ),
            candidateIntentFields: try OpportunityDocumentCodec.strings(
                raw["candidateIntentFields"], path: "candidateIntentFields"
            ),
            stableOperations: try OpportunityDocumentCodec.strings(
                raw["stableOperations"], path: "stableOperations"
            ),
            verificationIdeas: try OpportunityDocumentCodec.strings(
                raw["verificationIdeas"], path: "verificationIdeas"
            ),
            refusalIdeas: try OpportunityDocumentCodec.strings(
                raw["refusalIdeas"], path: "refusalIdeas"
            ),
            possibleDestination: try OpportunityDocumentCodec.destination(
                raw["possibleDestination"]
            ),
            supersedesObservationSHA256: try OpportunityDocumentCodec.strings(
                raw["supersedesObservationSHA256"],
                path: "supersedesObservationSHA256"
            )
        )
        try OpportunityDocumentValidator.validate(request)
        return request
    }
}

public struct OpportunityAssessmentCoverageRequest: Sendable {
    public let observationSHA256: String
    public let disposition: AssessmentObservationDisposition
    public let rationale: String
}

public struct OpportunityAssessmentRequest: Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-opportunity-assessment-request"

    public let id: String
    public let version: Int
    public let topic: String
    public let observationCoverage: [OpportunityAssessmentCoverageRequest]
    public let disposition: OpportunityDisposition
    public let transformationClass: TransformationClass?
    public let ownershipModes: [SourceOwnershipMode]
    public let intentSchema: TransformationIntentSchemaDescriptor?
    public let changeContract: ChangeContract?
    public let architectureBudgets: ArchitectureBudgets?
    public let stableOperations: [String]
    public let variableInputs: [String]
    public let semanticDecisions: [String]
    public let refusalConditions: [String]
    public let verificationRequirements: [String]
    public let selectedExemplarSHA256: [String]
    public let limitations: [String]
    public let supersedesAssessmentSHA256: String?

    public static func load(from url: URL) throws -> OpportunityAssessmentRequest {
        let raw = try OpportunityDocumentCodec.loadInputMapping(from: url)
        try OpportunityDocumentCodec.rejectUnknown(
            raw,
            allowed: OpportunityRequestKeys.assessment,
            context: "assessment request"
        )
        try OpportunityDocumentCodec.requireIdentity(
            raw,
            schema: currentSchema,
            format: formatIdentifier
        )
        guard let id = raw["id"]?.string,
              case .integer(let version)? = raw["version"],
              let topic = raw["topic"]?.string,
              let dispositionValue = raw["disposition"]?.string,
              let disposition = OpportunityDisposition(rawValue: dispositionValue),
              let coverageValues = raw["observationCoverage"]?.array else {
            throw OpportunityDocumentError.invalidDocument(
                "assessment request requires id, version, topic, disposition, and observationCoverage"
            )
        }
        let coverage = try parseCoverage(coverageValues)
        let transformationClass = try parseTransformationClass(raw["transformationClass"])
        let request = OpportunityAssessmentRequest(
            id: id,
            version: version,
            topic: topic,
            observationCoverage: coverage,
            disposition: disposition,
            transformationClass: transformationClass,
            ownershipModes: try OpportunityDocumentCodec.strings(
                raw["ownershipModes"], path: "ownershipModes"
            ).map { value in
                guard let mode = SourceOwnershipMode(rawValue: value) else {
                    throw OpportunityDocumentError.invalidDocument("ownershipModes is invalid")
                }
                return mode
            },
            intentSchema: try OpportunityDocumentCodec.decode(
                raw["intentSchema"], path: "intentSchema"
            ),
            changeContract: try raw["changeContract"].map { value in
                guard let rawValue = value.string, let contract = ChangeContract(rawValue: rawValue) else {
                    throw OpportunityDocumentError.invalidDocument("changeContract is invalid")
                }
                return contract
            },
            architectureBudgets: try OpportunityDocumentCodec.decode(
                raw["architectureBudgets"], path: "architectureBudgets"
            ),
            stableOperations: try OpportunityDocumentCodec.strings(
                raw["stableOperations"], path: "stableOperations"
            ),
            variableInputs: try OpportunityDocumentCodec.strings(
                raw["variableInputs"], path: "variableInputs"
            ),
            semanticDecisions: try OpportunityDocumentCodec.strings(
                raw["semanticDecisions"], path: "semanticDecisions"
            ),
            refusalConditions: try OpportunityDocumentCodec.strings(
                raw["refusalConditions"], path: "refusalConditions"
            ),
            verificationRequirements: try OpportunityDocumentCodec.strings(
                raw["verificationRequirements"], path: "verificationRequirements"
            ),
            selectedExemplarSHA256: try OpportunityDocumentCodec.strings(
                raw["selectedExemplarSHA256"], path: "selectedExemplarSHA256"
            ),
            limitations: try OpportunityDocumentCodec.strings(
                raw["limitations"], path: "limitations"
            ),
            supersedesAssessmentSHA256: try OpportunityDocumentCodec.optionalString(
                raw["supersedesAssessmentSHA256"], path: "supersedesAssessmentSHA256"
            )
        )
        try OpportunityDocumentValidator.validate(request)
        return request
    }

    private static func parseCoverage(
        _ values: [IntentValue]
    ) throws -> [OpportunityAssessmentCoverageRequest] {
        try values.map { value in
            guard let object = value.object else {
                throw OpportunityDocumentError.invalidDocument(
                    "observationCoverage entries must be objects"
                )
            }
            try OpportunityDocumentCodec.rejectUnknown(
                object,
                allowed: ["observationSHA256", "disposition", "rationale"],
                context: "observationCoverage"
            )
            guard let hash = object["observationSHA256"]?.string,
                  let dispositionValue = object["disposition"]?.string,
                  let disposition = AssessmentObservationDisposition(rawValue: dispositionValue),
                  let rationale = object["rationale"]?.string else {
                throw OpportunityDocumentError.invalidDocument(
                    "coverage requires observationSHA256, disposition, and rationale"
                )
            }
            return OpportunityAssessmentCoverageRequest(
                observationSHA256: hash,
                disposition: disposition,
                rationale: rationale
            )
        }
    }

    private static func parseTransformationClass(
        _ value: IntentValue?
    ) throws -> TransformationClass? {
        guard let value else { return nil }
        guard let string = value.string,
              let transformationClass = TransformationClass(rawValue: string) else {
            throw OpportunityDocumentError.invalidDocument("transformationClass is invalid")
        }
        return transformationClass
    }
}

public enum OpportunityDocumentLoader {
    public static func validate(_ value: RecipeOpportunityObservation) throws {
        try OpportunityDocumentValidator.validate(value)
    }

    public static func validate(_ value: RecipeOpportunityAssessment) throws {
        try OpportunityDocumentValidator.validate(value)
    }

    public static func loadObservation(from url: URL) throws -> RecipeOpportunityObservation {
        let value: RecipeOpportunityObservation = try OpportunityDocumentCodec.strictJSONDecode(
            from: url
        )
        try OpportunityDocumentValidator.validate(value)
        let hash = try canonicalSHA256(value)
        guard !value.supersedesObservationSHA256.contains(hash) else {
            throw OpportunityDocumentError.invalidDocument(
                "an observation cannot supersede its own content hash"
            )
        }
        return value
    }

    public static func loadAssessment(from url: URL) throws -> RecipeOpportunityAssessment {
        let value: RecipeOpportunityAssessment = try OpportunityDocumentCodec.strictJSONDecode(
            from: url
        )
        try OpportunityDocumentValidator.validate(value)
        return value
    }

    public static func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        try OpportunityDocumentCodec.canonicalData(value)
    }

    public static func canonicalSHA256<T: Encodable>(_ value: T) throws -> String {
        SHA256Digest.hexDigest(try canonicalData(value))
    }

    public static func prettyData<T: Encodable>(_ value: T) throws -> Data {
        try OpportunityDocumentCodec.prettyData(value)
    }

    public static func observationSetSHA256(_ hashes: [String]) -> String {
        SHA256Digest.hexDigest(hashes.sorted().joined(separator: "\n"))
    }
}

enum OpportunityDocumentLimits {
    static let maximumRequestBytes = 32 * 1_024
    static let maximumLedgerArtifactBytes = 2 * 1_024 * 1_024
    static let maximumAdvisoryBytes = 16 * 1_024
    static let maximumRationaleBytes = 2 * 1_024
    static let maximumListItemBytes = 256
    static let maximumListItems = 32
    static let maximumIdentifierBytes = 128
    static let maximumIndexedPaths = 50
    static let maximumIndexedDeclarations = 50
}

private enum OpportunityDocumentValidator {
    static func validate(_ request: OpportunityObservationRequest) throws {
        try portableIdentifier(request.id, path: "id")
        try topic(request.topic)
        try locator(request.reviewPath, path: "review")
        try request.taskID.map { try portableIdentifier($0, path: "taskID") }
        try request.specificationPath.map { try locator($0, path: "specification") }
        guard request.specificationPath == nil || request.taskID != nil else {
            throw OpportunityDocumentError.invalidDocument("specification requires taskID")
        }
        try request.planPath.map { try locator($0, path: "plan") }
        try request.proofPath.map { try locator($0, path: "proof") }
        try rationale(request.rationale, path: "gap.rationale")
        try request.recurrenceRationale.map {
            try rationale($0, path: "recurrenceRationale")
        }
        let lists: [(String, [String])] = [
            ("gap.recipesConsidered", request.recipesConsidered),
            ("semanticInputs", request.semanticInputs),
            ("candidateIntentFields", request.candidateIntentFields),
            ("stableOperations", request.stableOperations),
            ("verificationIdeas", request.verificationIdeas),
            ("refusalIdeas", request.refusalIdeas),
            ("supersedesObservationSHA256", request.supersedesObservationSHA256),
        ]
        for (path, values) in lists { try list(values, path: path) }
        for hash in request.supersedesObservationSHA256 {
            try digest(hash, path: "supersedesObservationSHA256")
        }
        if let attemptedRecipe = request.attemptedRecipe {
            try nonEmpty(attemptedRecipe, path: "gap.attemptedRecipe", maximum: 256)
        }
        let advisory = [request.rationale, request.recurrenceRationale]
            .compactMap { $0 } + lists.flatMap(\.1)
        guard advisory.reduce(0, { $0 + $1.utf8.count }) <=
                OpportunityDocumentLimits.maximumAdvisoryBytes else {
            throw OpportunityDocumentError.invalidDocument(
                "combined observer advisory text exceeds \(OpportunityDocumentLimits.maximumAdvisoryBytes) bytes"
            )
        }
        try rejectObviousCredentialMaterial(advisory)
    }

    static func validate(_ request: OpportunityAssessmentRequest) throws {
        try portableIdentifier(request.id, path: "id")
        try topic(request.topic)
        guard request.version > 0 else {
            throw OpportunityDocumentError.invalidDocument("version must be positive")
        }
        guard !request.observationCoverage.isEmpty else {
            throw OpportunityDocumentError.invalidDocument("observationCoverage must not be empty")
        }
        let hashes = request.observationCoverage.map(\.observationSHA256)
        try unique(hashes, path: "observationCoverage.observationSHA256")
        for entry in request.observationCoverage {
            try digest(entry.observationSHA256, path: "observationCoverage.observationSHA256")
            try rationale(entry.rationale, path: "observationCoverage.rationale")
        }
        let lists: [(String, [String])] = [
            ("stableOperations", request.stableOperations),
            ("variableInputs", request.variableInputs),
            ("semanticDecisions", request.semanticDecisions),
            ("refusalConditions", request.refusalConditions),
            ("verificationRequirements", request.verificationRequirements),
            ("selectedExemplarSHA256", request.selectedExemplarSHA256),
            ("limitations", request.limitations),
        ]
        for (path, values) in lists { try list(values, path: path) }
        for hash in request.selectedExemplarSHA256 {
            try digest(hash, path: "selectedExemplarSHA256")
        }
        if let supersedes = request.supersedesAssessmentSHA256 {
            try digest(supersedes, path: "supersedesAssessmentSHA256")
        }
        try validateRecipeContract(request)
        try validateSelectedExemplars(request)
        let prose = request.observationCoverage.map(\.rationale) + lists.flatMap(\.1)
        guard prose.reduce(0, { $0 + $1.utf8.count }) <=
                OpportunityDocumentLimits.maximumAdvisoryBytes else {
            throw OpportunityDocumentError.invalidDocument(
                "combined assessment text exceeds \(OpportunityDocumentLimits.maximumAdvisoryBytes) bytes"
            )
        }
        try rejectObviousCredentialMaterial(prose)
    }

    private static func validateRecipeContract(
        _ request: OpportunityAssessmentRequest
    ) throws {
        switch request.disposition {
        case .recipeEvolution, .newRecipe, .newBuiltInRecipe:
            let complete = [
                request.transformationClass != nil,
                !request.ownershipModes.isEmpty,
                request.intentSchema != nil,
                request.changeContract != nil,
                request.architectureBudgets != nil,
                !request.stableOperations.isEmpty,
                !request.refusalConditions.isEmpty,
                !request.verificationRequirements.isEmpty,
            ]
            guard complete.allSatisfy({ $0 }) else {
                throw OpportunityDocumentError.invalidDocument(
                    "recipe assessments require class, ownership, strict intent schema, change contract, budgets, stable operations, refusals, and verification"
                )
            }
            guard request.intentSchema?.rejectsUnknownKeys == true,
                  request.intentSchema?.version == 1 else {
                throw OpportunityDocumentError.invalidDocument(
                    "recipe candidate intent schema must be strict schema 1"
                )
            }
            try request.architectureBudgets.map(validateArchitectureBudgets)
        default:
            guard request.transformationClass == nil,
                  request.ownershipModes.isEmpty,
                  request.intentSchema == nil,
                  request.changeContract == nil,
                  request.architectureBudgets == nil else {
                throw OpportunityDocumentError.invalidDocument(
                    "non-recipe dispositions must not claim recipe execution contracts"
                )
            }
        }
    }

    private static func validateArchitectureBudgets(
        _ budgets: ArchitectureBudgets
    ) throws {
        let values = [
            budgets.maximumFilesCreated,
            budgets.maximumTypesIntroduced,
            budgets.maximumProtocolsIntroduced,
            budgets.maximumGeneratedLines,
            budgets.maximumGeneratedBytes,
            budgets.maximumPublicAPIGrowth,
        ]
        guard values.allSatisfy({ $0 >= 0 }) else {
            throw OpportunityDocumentError.invalidDocument(
                "candidate architecture budgets must be non-negative"
            )
        }
    }

    private static func validateSelectedExemplars(
        _ request: OpportunityAssessmentRequest
    ) throws {
        let coverage = Dictionary(uniqueKeysWithValues: request.observationCoverage.map {
            ($0.observationSHA256, $0.disposition)
        })
        guard request.selectedExemplarSHA256.allSatisfy({ coverage[$0] == .supporting }) else {
            throw OpportunityDocumentError.invalidDocument(
                "selected exemplars must be supporting covered observations"
            )
        }
    }

    static func validate(_ value: RecipeOpportunityObservation) throws {
        guard value.schema == RecipeOpportunityObservation.currentSchema,
              value.format == RecipeOpportunityObservation.formatIdentifier else {
            throw OpportunityDocumentError.unsupportedSchema(
                "expected \(RecipeOpportunityObservation.formatIdentifier) schema 1"
            )
        }
        try portableIdentifier(value.id, path: "id")
        try topic(value.topic)
        try nonEmpty(value.repositoryIdentity, path: "repositoryIdentity", maximum: 256)
        try nonEmpty(value.toolVersion, path: "toolVersion", maximum: 128)
        if let task = value.task {
            try portableIdentifier(task.id, path: "task.id")
            try task.specification.map(artifact)
        }
        try validateObservationBindings(value)
        try validateObservationAdvisory(value)
        try validateGapBinding(value)
        try sortedUnique(value.change.paths.map(\.path), path: "change.paths")
        try validate(value.change)
    }

    private static func validateObservationBindings(
        _ value: RecipeOpportunityObservation
    ) throws {
        try nonEmpty(value.review.base, path: "review.base", maximum: 4_096)
        try nonEmpty(value.review.candidate, path: "review.candidate", maximum: 4_096)
        guard !value.review.base.hasPrefix("/"), !value.review.base.hasPrefix("~"),
              !value.review.candidate.hasPrefix("/"), !value.review.candidate.hasPrefix("~") else {
            throw OpportunityDocumentError.invalidDocument(
                "review revisions must be portable revision or snapshot identities"
            )
        }
        let digests = [
            value.review.artifact.contentSHA256,
            value.review.baseSnapshotSHA256,
            value.review.baseSourceSnapshotSHA256,
            value.review.baseTopologySHA256,
            value.review.candidateSnapshotSHA256,
            value.review.candidateSourceSnapshotSHA256,
            value.review.candidateTopologySHA256,
            value.review.analysisConfigurationSHA256,
            value.review.ruleRegistrySHA256,
            value.review.reviewPolicySHA256,
            value.transformationRegistrySHA256,
            value.scenarioCatalogSHA256,
        ] + (value.review.featureSpecificationSHA256.map { [$0] } ?? [])
        for hash in digests { try digest(hash, path: "observation binding") }
        try artifact(value.review.artifact)
        try value.plan.map { try validate($0) }
        try value.proof.map { try validate($0, plan: value.plan) }
        try validateBoundProof(value)
        try value.change.overflow.map(artifact)
        guard value.change.productPathCount > 0 else {
            throw OpportunityDocumentError.invalidDocument(
                "an opportunity observation requires at least one product change"
            )
        }
        try rationale(value.gap.rationale, path: "gap.rationale")
        try list(value.supersedesObservationSHA256, path: "supersedesObservationSHA256")
        for hash in value.supersedesObservationSHA256 {
            try digest(hash, path: "supersedesObservationSHA256")
        }
    }

    private static func validateBoundProof(
        _ value: RecipeOpportunityObservation
    ) throws {
        guard let proof = value.proof, let plan = value.plan else { return }
        let matchesCandidate = proof.afterSourceSnapshotSHA256 ==
            value.review.candidateSourceSnapshotSHA256
        guard proof.matchesReviewCandidate == matchesCandidate,
              proof.commandCount >= 0 else {
            throw OpportunityDocumentError.invalidDocument(
                "proof candidate-match flag or command count is invalid"
            )
        }
        switch proof.status {
        case .passed:
            guard matchesCandidate,
                  !proof.checks.contains(where: { $0.status == .failed }),
                  Set(proof.appliedOperations) == Set(plan.operationIDs) else {
                throw OpportunityDocumentError.invalidDocument(
                    "passing proof binding is inconsistent with the review candidate"
                )
            }
        case .failed:
            guard proof.afterSourceSnapshotSHA256 == value.review.baseSourceSnapshotSHA256,
                  proof.afterSourceSnapshotSHA256 == proof.beforeSourceSnapshotSHA256,
                  proof.checks.contains(where: { $0.status == .failed }),
                  proof.appliedOperations.isEmpty else {
                throw OpportunityDocumentError.invalidDocument(
                    "failed proof binding is inconsistent with the unchanged review baseline"
                )
            }
        case .skipped:
            throw OpportunityDocumentError.invalidDocument(
                "a proof binding cannot have an overall skipped status"
            )
        }
    }

    private static func validateObservationAdvisory(
        _ value: RecipeOpportunityObservation
    ) throws {
        let request = OpportunityObservationRequest(
            id: value.id,
            topic: value.topic,
            reviewPath: value.review.artifact.repositoryRelativePath ?? "content-addressed",
            taskID: value.task?.id,
            specificationPath: value.task?.specification?.repositoryRelativePath,
            planPath: nil,
            proofPath: nil,
            category: value.gap.category,
            attemptedRecipe: value.gap.attemptedRecipe,
            recipesConsidered: value.gap.recipesConsidered,
            rationale: value.gap.rationale,
            recurrenceRationale: value.suggestions.recurrenceRationale,
            semanticInputs: value.suggestions.semanticInputs,
            candidateIntentFields: value.suggestions.candidateIntentFields,
            stableOperations: value.suggestions.stableOperations,
            verificationIdeas: value.suggestions.verificationIdeas,
            refusalIdeas: value.suggestions.refusalIdeas,
            possibleDestination: value.suggestions.possibleDestination,
            supersedesObservationSHA256: value.supersedesObservationSHA256
        )
        try validate(request)
        guard value.suggestions.origin == .observerSupplied else {
            throw OpportunityDocumentError.invalidDocument(
                "suggestions must remain observer-supplied advisory evidence"
            )
        }
        try sortedUnique(value.gap.recipesConsidered, path: "gap.recipesConsidered")
        try sortedUnique(value.suggestions.semanticInputs, path: "suggestions.semanticInputs")
        try sortedUnique(value.suggestions.candidateIntentFields, path: "suggestions.candidateIntentFields")
        try sortedUnique(value.suggestions.stableOperations, path: "suggestions.stableOperations")
        try sortedUnique(value.suggestions.verificationIdeas, path: "suggestions.verificationIdeas")
        try sortedUnique(value.suggestions.refusalIdeas, path: "suggestions.refusalIdeas")
        try sortedUnique(value.supersedesObservationSHA256, path: "supersedesObservationSHA256")
    }

    private static func validateGapBinding(
        _ value: RecipeOpportunityObservation
    ) throws {
        let derived = derivedGapCategory(plan: value.plan, proof: value.proof)
        let expectedOrigin: OpportunityEvidenceOrigin = derived == value.gap.category
            ? .engineDerived
            : .observerSupplied
        guard value.gap.origin == expectedOrigin else {
            throw OpportunityDocumentError.invalidDocument(
                "gap origin does not match the bound plan/proof evidence"
            )
        }
        guard (value.gap.attemptedRecipe == nil) ==
                (value.gap.attemptedRecipeInstalled == nil),
              value.gap.attemptedRecipe.map(value.gap.recipesConsidered.contains) ?? true else {
            throw OpportunityDocumentError.invalidDocument(
                "attempted recipe installation and considered-recipe bindings are inconsistent"
            )
        }
        if let descriptorSHA256 = value.gap.attemptedRecipeDescriptorSHA256 {
            try digest(descriptorSHA256, path: "gap.attemptedRecipeDescriptorSHA256")
            guard value.gap.attemptedRecipeInstalled == true else {
                throw OpportunityDocumentError.invalidDocument(
                    "only an installed attempted recipe may carry a descriptor hash"
                )
            }
        } else if value.gap.attemptedRecipeInstalled == true {
            throw OpportunityDocumentError.invalidDocument(
                "an installed attempted recipe requires its exact descriptor hash"
            )
        }
    }

    static func validate(_ value: RecipeOpportunityAssessment) throws {
        guard value.schema == RecipeOpportunityAssessment.currentSchema,
              value.format == RecipeOpportunityAssessment.formatIdentifier else {
            throw OpportunityDocumentError.unsupportedSchema(
                "expected \(RecipeOpportunityAssessment.formatIdentifier) schema 1"
            )
        }
        try portableIdentifier(value.id, path: "id")
        try topic(value.topic)
        try nonEmpty(value.toolVersion, path: "toolVersion", maximum: 128)
        guard value.version > 0, !value.observationCoverage.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                "assessment version must be positive and coverage must not be empty"
            )
        }
        let hashes = value.observationCoverage.map(\.observationSHA256)
        try sortedUnique(hashes, path: "observationCoverage")
        for coverage in value.observationCoverage {
            try digest(coverage.observationSHA256, path: "observationCoverage")
            try rationale(coverage.rationale, path: "observationCoverage.rationale")
        }
        try digest(value.topicObservationSetSHA256, path: "topicObservationSetSHA256")
        guard OpportunityDocumentLoader.observationSetSHA256(hashes) ==
                value.topicObservationSetSHA256 else {
            throw OpportunityDocumentError.invalidDocument(
                "topicObservationSetSHA256 does not match observationCoverage"
            )
        }
        try sortedUnique(value.selectedExemplarSHA256, path: "selectedExemplarSHA256")
        let coverageByHash = Dictionary(uniqueKeysWithValues: value.observationCoverage.map {
            ($0.observationSHA256, $0.disposition)
        })
        for hash in value.selectedExemplarSHA256 {
            try digest(hash, path: "selectedExemplarSHA256")
            guard coverageByHash[hash] == .supporting else {
                throw OpportunityDocumentError.invalidDocument(
                    "selected exemplars must be supporting covered observations"
                )
            }
        }
        if let supersedes = value.supersedesAssessmentSHA256 {
            try digest(supersedes, path: "supersedesAssessmentSHA256")
        }
        let request = OpportunityAssessmentRequest(
            id: value.id,
            version: value.version,
            topic: value.topic,
            observationCoverage: value.observationCoverage.map {
                OpportunityAssessmentCoverageRequest(
                    observationSHA256: $0.observationSHA256,
                    disposition: $0.disposition,
                    rationale: $0.rationale
                )
            },
            disposition: value.disposition,
            transformationClass: value.transformationClass,
            ownershipModes: value.ownershipModes,
            intentSchema: value.intentSchema,
            changeContract: value.changeContract,
            architectureBudgets: value.architectureBudgets,
            stableOperations: value.stableOperations,
            variableInputs: value.variableInputs,
            semanticDecisions: value.semanticDecisions,
            refusalConditions: value.refusalConditions,
            verificationRequirements: value.verificationRequirements,
            selectedExemplarSHA256: value.selectedExemplarSHA256,
            limitations: value.limitations,
            supersedesAssessmentSHA256: value.supersedesAssessmentSHA256
        )
        try validate(request)
        try sortedUnique(value.stableOperations, path: "stableOperations")
        try sortedUnique(value.variableInputs, path: "variableInputs")
        try sortedUnique(value.semanticDecisions, path: "semanticDecisions")
        try sortedUnique(value.refusalConditions, path: "refusalConditions")
        try sortedUnique(value.verificationRequirements, path: "verificationRequirements")
        try sortedUnique(value.limitations, path: "limitations")
    }

    private static func validate(_ value: OpportunityPlanBinding) throws {
        try artifact(value.artifact)
        for hash in [
            value.canonicalPlanSHA256, value.intentSHA256, value.recipeRegistrySHA256,
            value.sourceSnapshotSHA256, value.topologySHA256,
        ] { try digest(hash, path: "plan binding") }
        guard !value.recipe.isEmpty, !value.intentID.isEmpty else {
            throw OpportunityDocumentError.invalidDocument("plan binding identity is empty")
        }
        try sortedUnique(value.operationIDs, path: "plan.operationIDs")
        try sortedUnique(value.affectedPaths, path: "plan.affectedPaths")
        try sortedUnique(value.affectedSymbols, path: "plan.affectedSymbols")
        try sortedUnique(value.decisionIDs, path: "plan.decisionIDs")
        try sortedUnique(value.approvalIDs, path: "plan.approvalIDs")
        try sortedUnique(value.manualExtensionPoints, path: "plan.manualExtensionPoints")
        try sortedUnique(value.blockers, path: "plan.blockers")
        if let gaps = value.gaps {
            try unique(gaps.map(\.id), path: "plan.gaps.id")
            for gap in gaps {
                guard TransformationIdentifierForOpportunity.isValid(gap.id),
                      !gap.summary.isEmpty,
                      gap.summary.utf8.count <= 2_048 else {
                    throw OpportunityDocumentError.invalidDocument("plan gap is invalid")
                }
                try sortedUnique(gap.relatedDecisionIDs, path: "plan.gaps.relatedDecisionIDs")
                try sortedUnique(gap.relatedPaths, path: "plan.gaps.relatedPaths")
                try sortedUnique(gap.missingEvidence, path: "plan.gaps.missingEvidence")
                guard Set(gap.relatedDecisionIDs).isSubset(of: Set(value.decisionIDs)) else {
                    throw OpportunityDocumentError.invalidDocument(
                        "plan gap references an unknown decision"
                    )
                }
                for path in gap.relatedPaths {
                    try OpportunityDocumentCodec.validatePortableRelativePath(path)
                }
            }
        }
    }

    private static func validate(
        _ value: OpportunityProofBinding,
        plan: OpportunityPlanBinding?
    ) throws {
        try artifact(value.artifact)
        for hash in [
            value.planSHA256, value.beforeSourceSnapshotSHA256,
            value.afterSourceSnapshotSHA256,
        ] { try digest(hash, path: "proof binding") }
        guard let plan,
              value.planSHA256 == plan.canonicalPlanSHA256,
              value.recipe == plan.recipe,
              value.intentID == plan.intentID,
              value.beforeSourceSnapshotSHA256 == plan.sourceSnapshotSHA256 else {
            throw OpportunityDocumentError.invalidDocument(
                "proof binding does not match its plan"
            )
        }
        try sortedUnique(value.appliedOperations, path: "proof.appliedOperations")
        try unique(value.checks.map(\.name), path: "proof.checks.name")
    }

    private static func validate(_ value: OpportunityChangeIndex) throws {
        guard value.productPathCount >= 0,
              value.governancePathCount >= 0,
              value.operationalArtifactCount >= 0,
              value.declarationCount >= 0,
              value.reviewFindingCount >= 0,
              value.paths.count <= OpportunityDocumentLimits.maximumIndexedPaths,
              value.declarations.count <= OpportunityDocumentLimits.maximumIndexedDeclarations else {
            throw OpportunityDocumentError.invalidDocument("change-index counts are invalid")
        }
        let indexedScopeCount = value.productPathCount + value.governancePathCount +
            value.operationalArtifactCount
        if value.overflow == nil {
            guard indexedScopeCount == value.paths.count,
                  value.declarationCount == value.declarations.count else {
                throw OpportunityDocumentError.invalidDocument(
                    "change-index counts do not match the complete inline indexes"
                )
            }
        } else {
            guard indexedScopeCount >= value.paths.count,
                  value.declarationCount >= value.declarations.count else {
                throw OpportunityDocumentError.invalidDocument(
                    "change-index overflow counts are smaller than their inline indexes"
                )
            }
        }
        for path in value.paths {
            try OpportunityDocumentCodec.validatePortableRelativePath(path.path)
            try path.previousPath.map(OpportunityDocumentCodec.validatePortableRelativePath)
            for hash in [path.beforeSHA256, path.afterSHA256].compactMap({ $0 }) {
                try digest(hash, path: "change.paths")
            }
        }
        for declaration in value.declarations {
            try OpportunityDocumentCodec.validatePortableRelativePath(declaration.path)
            guard declaration.line > 0 else {
                throw OpportunityDocumentError.invalidDocument(
                    "changed declaration lines must be positive"
                )
            }
        }
    }

    private static func derivedGapCategory(
        plan: OpportunityPlanBinding?,
        proof: OpportunityProofBinding?
    ) -> OpportunityGapCategory? {
        if proof?.status == .failed { return .verificationFailure }
        guard let plan else { return nil }
        return OpportunityGapCategory.engineDerived(
            gaps: plan.gapPackets,
            assessment: plan.assessment,
            hasManualExtension: !plan.manualExtensionPoints.isEmpty
        )
    }

    private static func artifact(_ value: OpportunityArtifactReference) throws {
        try digest(value.contentSHA256, path: "artifact.contentSHA256")
        if let path = value.repositoryRelativePath {
            try OpportunityDocumentCodec.validatePortableRelativePath(path)
        }
    }

    private static func portableIdentifier(_ value: String, path: String) throws {
        guard (1...OpportunityDocumentLimits.maximumIdentifierBytes).contains(value.utf8.count),
              let first = value.utf8.first,
              let last = value.utf8.last,
              isASCIIAlphanumeric(first), isASCIIAlphanumeric(last),
              value.utf8.allSatisfy({
                  isASCIIAlphanumeric($0) || $0 == 45 || $0 == 46 || $0 == 95
              }) else {
            throw OpportunityDocumentError.invalidDocument(
                "\(path) must be a portable identifier of at most \(OpportunityDocumentLimits.maximumIdentifierBytes) bytes"
            )
        }
    }

    private static func topic(_ value: String) throws {
        guard value.range(of: "^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$", options: .regularExpression) != nil,
              value.utf8.count <= OpportunityDocumentLimits.maximumIdentifierBytes else {
            throw OpportunityDocumentError.invalidDocument(
                "topic must be lowercase kebab-case"
            )
        }
    }

    private static func rationale(_ value: String, path: String) throws {
        try nonEmpty(value, path: path, maximum: OpportunityDocumentLimits.maximumRationaleBytes)
        try safeText(value, path: path)
    }

    private static func list(_ values: [String], path: String) throws {
        guard values.count <= OpportunityDocumentLimits.maximumListItems else {
            throw OpportunityDocumentError.invalidDocument(
                "\(path) exceeds \(OpportunityDocumentLimits.maximumListItems) items"
            )
        }
        try unique(values, path: path)
        for value in values {
            try nonEmpty(
                value,
                path: path,
                maximum: OpportunityDocumentLimits.maximumListItemBytes
            )
            try safeText(value, path: path)
        }
    }

    private static func unique(_ values: [String], path: String) throws {
        guard Set(values).count == values.count else {
            throw OpportunityDocumentError.invalidDocument("\(path) contains duplicates")
        }
    }

    private static func sortedUnique(_ values: [String], path: String) throws {
        try unique(values, path: path)
        guard values == values.sorted() else {
            throw OpportunityDocumentError.invalidDocument("\(path) is not canonically sorted")
        }
    }

    private static func nonEmpty(_ value: String, path: String, maximum: Int) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.utf8.count <= maximum else {
            throw OpportunityDocumentError.invalidDocument(
                "\(path) must be non-empty and at most \(maximum) bytes"
            )
        }
    }

    private static func locator(_ value: String, path: String) throws {
        try nonEmpty(value, path: path, maximum: 4_096)
        guard value.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else {
            throw OpportunityDocumentError.invalidDocument(
                "\(path) contains prohibited locator characters"
            )
        }
    }

    private static func safeText(_ value: String, path: String) throws {
        guard value.unicodeScalars.allSatisfy({ scalar in
            scalar.value == 10 || scalar.value >= 32
        }) else {
            throw OpportunityDocumentError.invalidDocument(
                "\(path) contains prohibited control characters"
            )
        }
    }

    private static func digest(_ value: String, path: String) throws {
        guard SHA256Digest.isCanonicalHexDigest(value) else {
            throw OpportunityDocumentError.invalidDocument(
                "\(path) must contain canonical SHA-256 values"
            )
        }
    }

    private static func rejectObviousCredentialMaterial(_ values: [String]) throws {
        let credentialPatterns = [
            "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----",
            "\\bgh[pousr]_[A-Za-z0-9]{20,}\\b",
            "\\bsk-[A-Za-z0-9_-]{20,}\\b",
            "\\bAKIA[A-Z0-9]{16}\\b",
        ]
        guard !values.contains(where: { value in
            credentialPatterns.contains(where: {
                value.range(of: $0, options: .regularExpression) != nil
            })
        }) else {
            throw OpportunityDocumentError.invalidDocument(
                "observer prose contains credential-shaped material; provide a redacted rationale"
            )
        }
        let prohibitedPayloadPatterns = [
            "```",
            "(?m)^\\s*(?:export\\s+)?[A-Za-z_][A-Za-z0-9_]{1,63}=\\S+",
            "(?m)^\\s*(?:public\\s+|private\\s+|fileprivate\\s+|internal\\s+|package\\s+)?(?:import|struct|class|actor|enum|protocol|extension|func|let|var)\\s+",
        ]
        guard !values.contains(where: { value in
            prohibitedPayloadPatterns.contains(where: {
                value.range(of: $0, options: .regularExpression) != nil
            })
        }) else {
            throw OpportunityDocumentError.invalidDocument(
                "advisory text must not embed source excerpts, fenced content, or environment dumps; bind an artifact instead"
            )
        }
    }

    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) ||
            (byte >= 65 && byte <= 90) ||
            (byte >= 97 && byte <= 122)
    }
}

private enum TransformationIdentifierForOpportunity {
    static func isValid(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count),
              let first = value.utf8.first,
              let last = value.utf8.last,
              alphaNumeric(first), alphaNumeric(last) else { return false }
        return value.utf8.allSatisfy { alphaNumeric($0) || $0 == 45 || $0 == 46 || $0 == 95 }
    }

    private static func alphaNumeric(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}

enum OpportunityDocumentCodec {
    static func iso8601(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    static func loadInputMapping(from url: URL) throws -> [String: IntentValue] {
        let data = try Data(contentsOf: url)
        guard data.count <= OpportunityDocumentLimits.maximumRequestBytes else {
            throw OpportunityDocumentError.invalidDocument(
                "request exceeds \(OpportunityDocumentLimits.maximumRequestBytes) bytes"
            )
        }
        do {
            if url.pathExtension.lowercased() == "json" {
                guard let source = String(data: data, encoding: .utf8) else {
                    throw OpportunityDocumentError.invalidDocument("request is not valid UTF-8")
                }
                // JSONDecoder accepts duplicate object keys. Parse with Yams first
                // so request meaning cannot depend on decoder-specific key choice.
                _ = try Yams.load(yaml: source)
                return try JSONDecoder().decode([String: IntentValue].self, from: data)
            }
            return try YAMLDecoder().decode([String: IntentValue].self, from: data)
        } catch let error as OpportunityDocumentError {
            throw error
        } catch {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
    }

    static func strictJSONDecode<T: Codable>(from url: URL) throws -> T {
        let data = try Data(contentsOf: url)
        guard data.count <= OpportunityDocumentLimits.maximumLedgerArtifactBytes else {
            throw OpportunityDocumentError.invalidDocument(
                "ledger artifact exceeds \(OpportunityDocumentLimits.maximumLedgerArtifactBytes) bytes"
            )
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw OpportunityDocumentError.invalidDocument("ledger artifact is not valid UTF-8")
        }
        do {
            // Keep duplicate-key handling consistent with signed trust documents.
            _ = try Yams.load(yaml: source)
        } catch {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let value: T
        do {
            value = try decoder.decode(T.self, from: data)
        } catch {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
        let canonical = try canonicalData(value)
        let suppliedObject = try JSONSerialization.jsonObject(with: data)
        let canonicalObject = try JSONSerialization.jsonObject(with: canonical)
        try rejectUnknownJSONKeys(suppliedObject, canonical: canonicalObject, path: "")
        return value
    }

    static func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func prettyData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func requireIdentity(
        _ raw: [String: IntentValue],
        schema: Int,
        format: String
    ) throws {
        guard raw["schema"] == .integer(schema),
              raw["format"] == .string(format) else {
            throw OpportunityDocumentError.unsupportedSchema(
                "expected \(format) schema \(schema)"
            )
        }
    }

    static func rejectUnknown(
        _ object: [String: IntentValue],
        allowed: Set<String>,
        context: String
    ) throws {
        let unknown = Set(object.keys).subtracting(allowed)
        guard unknown.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                "unknown \(context) key(s): \(unknown.sorted().joined(separator: ", "))"
            )
        }
    }

    static func strings(_ value: IntentValue?, path: String) throws -> [String] {
        guard let value else { return [] }
        guard let values = value.array,
              values.allSatisfy({ $0.string != nil }) else {
            throw OpportunityDocumentError.invalidDocument("\(path) must be a string array")
        }
        return values.compactMap(\.string)
    }

    static func optionalString(_ value: IntentValue?, path: String) throws -> String? {
        guard let value else { return nil }
        guard let string = value.string else {
            throw OpportunityDocumentError.invalidDocument("\(path) must be a string")
        }
        return string
    }

    static func decode<T: Decodable>(_ value: IntentValue?, path: String) throws -> T? {
        guard let value else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
        } catch {
            throw OpportunityDocumentError.invalidDocument("\(path) is invalid: \(error.localizedDescription)")
        }
    }

    static func destination(_ value: IntentValue?) throws -> OpportunityInstitutionalDestination {
        guard let value else { return .undecided }
        guard let string = value.string,
              let destination = OpportunityInstitutionalDestination(rawValue: string) else {
            throw OpportunityDocumentError.invalidDocument("possibleDestination is invalid")
        }
        return destination
    }

    static func validatePortableRelativePath(_ path: String) throws {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("~"),
              !path.contains("\\") else {
            throw OpportunityDocumentError.unsafePath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw OpportunityDocumentError.unsafePath(path)
        }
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
                throw OpportunityDocumentError.invalidDocument(
                    "unknown key '\(path.isEmpty ? key : path + "." + key)'"
                )
            }
            for key in supplied.keys.sorted() {
                guard let canonicalValue = canonical[key], let suppliedValue = supplied[key] else {
                    continue
                }
                try rejectUnknownJSONKeys(
                    suppliedValue,
                    canonical: canonicalValue,
                    path: path.isEmpty ? key : path + "." + key
                )
            }
        } else if let supplied = supplied as? [Any],
                  let canonical = canonical as? [Any],
                  supplied.count == canonical.count {
            for index in supplied.indices {
                try rejectUnknownJSONKeys(
                    supplied[index],
                    canonical: canonical[index],
                    path: "\(path)[\(index)]"
                )
            }
        }
    }
}
