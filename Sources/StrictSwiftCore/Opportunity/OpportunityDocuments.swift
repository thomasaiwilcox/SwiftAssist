import Foundation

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
