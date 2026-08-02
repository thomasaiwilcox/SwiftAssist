import Foundation

public struct RecipeCandidateApprovalPayload: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-candidate-approval"

    public let schema: Int
    public let format: String
    public let repositoryIdentity: String
    public let trustPolicySHA256: String
    public let candidateAssessmentSHA256: String
    public let approvedAt: Date
    public let validUntil: Date

    public init(
        repositoryIdentity: String,
        trustPolicySHA256: String,
        candidateAssessmentSHA256: String,
        approvedAt: Date,
        validUntil: Date
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.repositoryIdentity = repositoryIdentity
        self.trustPolicySHA256 = trustPolicySHA256
        self.candidateAssessmentSHA256 = candidateAssessmentSHA256
        self.approvedAt = Date(timeIntervalSince1970: floor(approvedAt.timeIntervalSince1970))
        self.validUntil = Date(timeIntervalSince1970: floor(validUntil.timeIntervalSince1970))
    }
}

public struct RecipeCandidateApproval: Codable, Hashable, Sendable {
    public let payload: RecipeCandidateApprovalPayload
    public let signatures: [RecipeTrustSignature]

    public init(payload: RecipeCandidateApprovalPayload, signatures: [RecipeTrustSignature]) {
        self.payload = payload
        self.signatures = signatures.sorted { $0.signer < $1.signer }
    }

    public func validate(policy: RecipeTrustPolicy, now: Date = Date()) throws {
        guard payload.schema == RecipeCandidateApprovalPayload.currentSchema,
              payload.format == RecipeCandidateApprovalPayload.formatIdentifier,
              payload.repositoryIdentity == policy.repositoryIdentity,
              payload.trustPolicySHA256 == policy.sha256,
              payload.approvedAt.timeIntervalSince1970 >= 0,
              payload.validUntil > payload.approvedAt,
              now >= payload.approvedAt,
              now <= payload.validUntil,
              payload.validUntil.timeIntervalSince(payload.approvedAt) <=
                Double(policy.requirements.candidateApprovalLifetimeSeconds),
              signatures.count <= 16,
              SHA256Digest.isCanonicalHexDigest(payload.candidateAssessmentSHA256) else {
            throw RecipeTrustError.invalidDocument("candidate approval bindings are stale or expired")
        }
        guard signatures == signatures.sorted(by: { $0.signer < $1.signer }) else {
            throw RecipeTrustError.invalidDocument("candidate signatures are not canonically ordered")
        }
        try RecipeTrustSigner.verify(
            signatures,
            payload: payload,
            namespace: "swiftassist-candidate-approval",
            requiredRole: .reviewer,
            minimumSignatures: policy.requirements.candidateReviewerSignatures,
            policy: policy,
            verificationDate: payload.approvedAt
        )
    }
}

public struct RecipeAdmissionPayload: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-admission"

    public let schema: Int
    public let format: String
    public let repositoryIdentity: String
    public let trustPolicySHA256: String
    public let recipe: String
    public let manifestSHA256: String
    public let scenarioBundleSHA256: String
    public let candidateApprovalSHA256: String
    public let admittedAt: Date

    public init(
        repositoryIdentity: String,
        trustPolicySHA256: String,
        recipe: String,
        manifestSHA256: String,
        scenarioBundleSHA256: String,
        candidateApprovalSHA256: String,
        admittedAt: Date
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.repositoryIdentity = repositoryIdentity
        self.trustPolicySHA256 = trustPolicySHA256
        self.recipe = recipe
        self.manifestSHA256 = manifestSHA256
        self.scenarioBundleSHA256 = scenarioBundleSHA256
        self.candidateApprovalSHA256 = candidateApprovalSHA256
        self.admittedAt = Date(timeIntervalSince1970: floor(admittedAt.timeIntervalSince1970))
    }
}

public struct RecipeAdmissionRecord: Codable, Hashable, Sendable {
    public let payload: RecipeAdmissionPayload
    public let signatures: [RecipeTrustSignature]

    public init(payload: RecipeAdmissionPayload, signatures: [RecipeTrustSignature]) {
        self.payload = payload
        self.signatures = signatures.sorted { $0.signer < $1.signer }
    }

    public func validate(policy: RecipeTrustPolicy, now: Date = Date()) throws {
        guard payload.schema == RecipeAdmissionPayload.currentSchema,
              payload.format == RecipeAdmissionPayload.formatIdentifier,
              payload.repositoryIdentity == policy.repositoryIdentity,
              payload.trustPolicySHA256 == policy.sha256,
              payload.admittedAt.timeIntervalSince1970 >= 0,
              payload.admittedAt <= now,
              signatures.count <= 16,
              SHA256Digest.isCanonicalHexDigest(payload.manifestSHA256),
              SHA256Digest.isCanonicalHexDigest(payload.scenarioBundleSHA256),
              SHA256Digest.isCanonicalHexDigest(payload.candidateApprovalSHA256) else {
            throw RecipeTrustError.invalidDocument("recipe admission bindings are stale")
        }
        guard signatures == signatures.sorted(by: { $0.signer < $1.signer }) else {
            throw RecipeTrustError.invalidDocument("admission signatures are not canonically ordered")
        }
        try RecipeTrustSigner.verify(
            signatures,
            payload: payload,
            namespace: "swiftassist-recipe-admission",
            requiredRole: .maintainer,
            minimumSignatures: policy.requirements.admissionMaintainerSignatures,
            policy: policy,
            verificationDate: payload.admittedAt
        )
    }
}

public enum TrustedRecipeStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case active
    case deprecated
    case revoked
}

public struct TrustedRecipeRegistryEntry: Codable, Hashable, Sendable {
    public let recipe: String
    public let packagePath: String
    public let manifestSHA256: String
    public let scenarioBundleSHA256: String
    public let admissionPath: String
    public let admissionSHA256: String
    public let candidateApprovalPath: String
    public let candidateApprovalSHA256: String
    public let status: TrustedRecipeStatus
    public let statusReason: String?
    public let publishedAt: Date
    public let statusChangedAt: Date?

    public init(
        recipe: String,
        packagePath: String,
        manifestSHA256: String,
        scenarioBundleSHA256: String,
        admissionPath: String,
        admissionSHA256: String,
        candidateApprovalPath: String,
        candidateApprovalSHA256: String,
        status: TrustedRecipeStatus = .active,
        statusReason: String? = nil,
        publishedAt: Date,
        statusChangedAt: Date? = nil
    ) {
        self.recipe = recipe
        self.packagePath = packagePath
        self.manifestSHA256 = manifestSHA256
        self.scenarioBundleSHA256 = scenarioBundleSHA256
        self.admissionPath = admissionPath
        self.admissionSHA256 = admissionSHA256
        self.candidateApprovalPath = candidateApprovalPath
        self.candidateApprovalSHA256 = candidateApprovalSHA256
        self.status = status
        self.statusReason = statusReason
        self.publishedAt = Date(timeIntervalSince1970: floor(publishedAt.timeIntervalSince1970))
        self.statusChangedAt = statusChangedAt.map {
            Date(timeIntervalSince1970: floor($0.timeIntervalSince1970))
        }
    }
}

public struct TrustedRecipeRegistryPayload: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-trusted-recipe-registry"

    public let schema: Int
    public let format: String
    public let repositoryIdentity: String
    public let trustPolicySHA256: String
    public let version: Int
    public let previousRegistrySHA256: String?
    public let publishedAt: Date
    public let entries: [TrustedRecipeRegistryEntry]

    public init(
        repositoryIdentity: String,
        trustPolicySHA256: String,
        version: Int,
        previousRegistrySHA256: String?,
        publishedAt: Date,
        entries: [TrustedRecipeRegistryEntry]
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.repositoryIdentity = repositoryIdentity
        self.trustPolicySHA256 = trustPolicySHA256
        self.version = version
        self.previousRegistrySHA256 = previousRegistrySHA256
        self.publishedAt = Date(timeIntervalSince1970: floor(publishedAt.timeIntervalSince1970))
        self.entries = entries.sorted { $0.recipe < $1.recipe }
    }
}

public struct TrustedRecipeRegistryDocument: Codable, Hashable, Sendable {
    public let payload: TrustedRecipeRegistryPayload
    public let signatures: [RecipeTrustSignature]

    public init(payload: TrustedRecipeRegistryPayload, signatures: [RecipeTrustSignature]) {
        self.payload = payload
        self.signatures = signatures.sorted { $0.signer < $1.signer }
    }

    public func validate(policy: RecipeTrustPolicy, now: Date = Date()) throws {
        guard payload.schema == TrustedRecipeRegistryPayload.currentSchema,
              payload.format == TrustedRecipeRegistryPayload.formatIdentifier,
              payload.repositoryIdentity == policy.repositoryIdentity,
              payload.trustPolicySHA256 == policy.sha256,
              (1...100_000).contains(payload.version),
              payload.publishedAt.timeIntervalSince1970 >= 0,
              payload.publishedAt <= now,
              payload.entries.count <= 256,
              Set(payload.entries.map(\.recipe)).count == payload.entries.count,
              payload.entries == payload.entries.sorted(by: { $0.recipe < $1.recipe }),
              payload.entries.allSatisfy({ entry in
                  !entry.recipe.isEmpty && entry.recipe.utf8.count <= 256 &&
                      entry.publishedAt.timeIntervalSince1970 >= 0 &&
                      entry.publishedAt <= payload.publishedAt &&
                      ((entry.status == .active && entry.statusReason == nil && entry.statusChangedAt == nil) ||
                       (entry.status != .active &&
                        entry.statusReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
                        (entry.statusReason?.utf8.count ?? 0) <= 2_048 &&
                        entry.statusReason?.unicodeScalars.allSatisfy({
                            $0.value >= 32 && $0.value != 127
                        }) == true &&
                        entry.statusChangedAt.map {
                            $0 >= entry.publishedAt && $0 <= payload.publishedAt
                        } == true))
              }),
              signatures == signatures.sorted(by: { $0.signer < $1.signer }),
              signatures.count <= 16,
              payload.previousRegistrySHA256.map(SHA256Digest.isCanonicalHexDigest) ?? true else {
            throw RecipeTrustError.invalidDocument("registry bindings, version, or entries are invalid")
        }
        try RecipeTrustSigner.verify(
            signatures,
            payload: payload,
            namespace: "swiftassist-recipe-registry",
            requiredRole: .maintainer,
            minimumSignatures: policy.requirements.registryMaintainerSignatures,
            policy: policy,
            verificationDate: payload.publishedAt
        )
    }
}

public enum TrustedRecipeRegistryLoader {
    public static let registryPath = ".swiftassist/recipes/trusted-registry.json"

    public static func discover(in projectRoot: URL) throws -> TransformationRegistry {
        let registryURL = projectRoot.appendingPathComponent(registryPath)
        guard FileManager.default.fileExists(atPath: registryURL.path) else { return .builtIn }
        let (policy, _, _) = try RecipeTrustPolicy.discover(in: projectRoot)
        let (document, _): (TrustedRecipeRegistryDocument, Data) = try TrustedJSON.load(from: registryURL)
        try validateHistory(document, projectRoot: projectRoot, policy: policy)
        return try validate(document: document, in: projectRoot, policy: policy)
    }

    public static func validate(
        document: TrustedRecipeRegistryDocument,
        in projectRoot: URL,
        policy: RecipeTrustPolicy
    ) throws -> TransformationRegistry {
        try document.validate(policy: policy)
        var recipes: [any TransformationRecipe] = []
        for entry in document.payload.entries {
            let recipe = try load(entry: entry, projectRoot: projectRoot, policy: policy)
            if entry.status == .active { recipes.append(recipe) }
        }
        return try TransformationRegistry.builtIn.adding(recipes)
    }

    public static func loadDocument(
        in projectRoot: URL
    ) throws -> (TrustedRecipeRegistryDocument, Data)? {
        let url = projectRoot.appendingPathComponent(registryPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let value: (TrustedRecipeRegistryDocument, Data) = try TrustedJSON.load(from: url)
        return value
    }

    private static func load(
        entry: TrustedRecipeRegistryEntry,
        projectRoot: URL,
        policy: RecipeTrustPolicy
    ) throws -> DeclarativeRecipe {
        for hash in [
            entry.manifestSHA256, entry.scenarioBundleSHA256,
            entry.admissionSHA256, entry.candidateApprovalSHA256,
        ] where !SHA256Digest.isCanonicalHexDigest(hash) {
            throw DeclarativeRecipeError.untrustedRegistry("entry '\(entry.recipe)' contains an invalid digest")
        }
        _ = try TrustedRecipePath.resolve(entry.packagePath, in: projectRoot, directory: true)
        let manifestURL = try TrustedRecipePath.resolve(
            entry.packagePath + "/recipe.json",
            in: projectRoot
        )
        let manifestData = try Data(contentsOf: manifestURL)
        guard SHA256Digest.hexDigest(manifestData) == entry.manifestSHA256 else {
            throw DeclarativeRecipeError.untrustedRegistry("manifest hash changed for \(entry.recipe)")
        }
        let manifest = try DeclarativeRecipeManifest.load(from: manifestURL)
        guard manifest.descriptor.versionedID == entry.recipe else {
            throw DeclarativeRecipeError.untrustedRegistry("manifest recipe identity changed")
        }
        let scenariosURL = try TrustedRecipePath.resolve(
            entry.packagePath + "/Scenarios",
            in: projectRoot,
            directory: true
        )
        guard try DeclarativeRecipeScenarioBundle.sha256(at: scenariosURL) == entry.scenarioBundleSHA256 else {
            throw DeclarativeRecipeError.untrustedRegistry("scenario bundle changed for \(entry.recipe)")
        }
        let approvalURL = try TrustedRecipePath.resolve(entry.candidateApprovalPath, in: projectRoot)
        let (approval, approvalData): (RecipeCandidateApproval, Data) = try TrustedJSON.load(from: approvalURL)
        guard SHA256Digest.hexDigest(approvalData) == entry.candidateApprovalSHA256,
              approval.payload.candidateAssessmentSHA256 == manifest.candidateAssessmentSHA256 else {
            throw DeclarativeRecipeError.untrustedRegistry("candidate approval binding changed")
        }
        let admissionURL = try TrustedRecipePath.resolve(entry.admissionPath, in: projectRoot)
        let (admission, admissionData): (RecipeAdmissionRecord, Data) = try TrustedJSON.load(from: admissionURL)
        guard SHA256Digest.hexDigest(admissionData) == entry.admissionSHA256,
              admission.payload.recipe == entry.recipe,
              admission.payload.manifestSHA256 == entry.manifestSHA256,
              admission.payload.scenarioBundleSHA256 == entry.scenarioBundleSHA256,
              admission.payload.candidateApprovalSHA256 == entry.candidateApprovalSHA256 else {
            throw DeclarativeRecipeError.untrustedRegistry("admission binding changed")
        }
        try admission.validate(policy: policy, now: entry.publishedAt)
        try approval.validate(policy: policy, now: admission.payload.admittedAt)
        return try DeclarativeRecipe(manifest: manifest)
    }

    private static func validateHistory(
        _ document: TrustedRecipeRegistryDocument,
        projectRoot: URL,
        policy: RecipeTrustPolicy
    ) throws {
        try document.validate(policy: policy)
        var current = document
        while let predecessor = current.payload.previousRegistrySHA256 {
            guard current.payload.version > 1 else {
                throw DeclarativeRecipeError.untrustedRegistry("registry version and predecessor are inconsistent")
            }
            let path = ".swiftassist/recipes/registry/registry-v\(current.payload.version - 1)-\(predecessor).json"
            let url = try TrustedRecipePath.resolve(path, in: projectRoot)
            let (prior, data): (TrustedRecipeRegistryDocument, Data) = try TrustedJSON.load(from: url)
            guard SHA256Digest.hexDigest(data) == predecessor,
                  prior.payload.version == current.payload.version - 1,
                  prior.payload.publishedAt <= current.payload.publishedAt else {
                throw DeclarativeRecipeError.untrustedRegistry("registry predecessor chain is stale or tampered")
            }
            try prior.validate(policy: policy)
            try validateTransition(from: prior, to: current)
            current = prior
        }
        guard current.payload.version == 1,
              current.payload.entries.allSatisfy({ $0.status == .active }) else {
            throw DeclarativeRecipeError.untrustedRegistry("registry history does not terminate at version 1")
        }
    }

    private static func validateTransition(
        from prior: TrustedRecipeRegistryDocument,
        to successor: TrustedRecipeRegistryDocument
    ) throws {
        let priorEntries = Dictionary(uniqueKeysWithValues: prior.payload.entries.map { ($0.recipe, $0) })
        let successorEntries = Dictionary(
            uniqueKeysWithValues: successor.payload.entries.map { ($0.recipe, $0) }
        )
        for (recipe, old) in priorEntries {
            guard let new = successorEntries[recipe] else {
                throw DeclarativeRecipeError.untrustedRegistry(
                    "registry transition removed published recipe version \(recipe)"
                )
            }
            guard immutableRecipeBinding(old) == immutableRecipeBinding(new) else {
                throw DeclarativeRecipeError.untrustedRegistry(
                    "registry transition changed immutable bindings for \(recipe)"
                )
            }
            let transition = (old.status, new.status)
            guard transition == (.active, .active) ||
                    transition == (.active, .deprecated) ||
                    transition == (.active, .revoked) ||
                    transition == (.deprecated, .deprecated) ||
                    transition == (.deprecated, .revoked) ||
                    transition == (.revoked, .revoked) else {
                throw DeclarativeRecipeError.untrustedRegistry(
                    "registry transition reactivated \(recipe)"
                )
            }
            if old.status == new.status {
                guard old == new else {
                    throw DeclarativeRecipeError.untrustedRegistry(
                        "registry transition rewrote unchanged status metadata for \(recipe)"
                    )
                }
            } else {
                guard new.statusChangedAt.map({ $0 >= prior.payload.publishedAt }) == true else {
                    throw DeclarativeRecipeError.untrustedRegistry(
                        "registry status change predates its predecessor for \(recipe)"
                    )
                }
            }
        }
        let additions = successorEntries.keys.filter { priorEntries[$0] == nil }
        guard additions.allSatisfy({
            successorEntries[$0].map {
                $0.status == .active && $0.publishedAt >= prior.payload.publishedAt
            } == true
        }) else {
            throw DeclarativeRecipeError.untrustedRegistry(
                "registry addition predates its predecessor"
            )
        }
    }

    private static func immutableRecipeBinding(
        _ entry: TrustedRecipeRegistryEntry
    ) -> [String] {
        [
            entry.recipe, entry.packagePath, entry.manifestSHA256,
            entry.scenarioBundleSHA256, entry.admissionPath, entry.admissionSHA256,
            entry.candidateApprovalPath, entry.candidateApprovalSHA256,
            String(entry.publishedAt.timeIntervalSince1970),
        ]
    }
}

public enum TrustedRecipePath {
    public static func resolve(
        _ path: String,
        in root: URL,
        directory: Bool = false
    ) throws -> URL {
        try TransformationPathValidator.validate(path)
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let unresolved = canonicalRoot.appendingPathComponent(path).standardizedFileURL
        var cursor = canonicalRoot
        for component in path.split(separator: "/") {
            cursor.appendPathComponent(String(component))
            let values = try cursor.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw DeclarativeRecipeError.untrustedRegistry("path contains a symlink: \(path)")
            }
        }
        let resolved = unresolved.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path.hasPrefix(canonicalRoot.path + "/") else {
            throw DeclarativeRecipeError.untrustedRegistry("path escapes repository: \(path)")
        }
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true,
              directory ? values.isDirectory == true : values.isRegularFile == true else {
            throw DeclarativeRecipeError.untrustedRegistry("path has the wrong file type: \(path)")
        }
        return resolved
    }

    public static func relative(_ url: URL, to root: URL) throws -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else {
            throw DeclarativeRecipeError.untrustedRegistry("artifact is outside the repository")
        }
        let relative = String(path.dropFirst(rootPath.count + 1))
        try TransformationPathValidator.validate(relative)
        return relative
    }
}
