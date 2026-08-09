import Foundation
import Yams

public enum RecipeTrustError: Error, LocalizedError, Equatable {
    case missingPolicy
    case invalidDocument(String)
    case unknownIdentity(String)
    case unauthorizedRole(String)
    case invalidSignature(String)
    case thresholdNotMet(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingPolicy:
            return "No .swiftassist/recipe-trust-policy.json is configured."
        case .invalidDocument(let detail): return "Invalid recipe trust document: \(detail)"
        case .unknownIdentity(let identity): return "Unknown recipe trust identity '\(identity)'."
        case .unauthorizedRole(let detail): return "Recipe trust role is not authorised: \(detail)"
        case .invalidSignature(let detail): return "Invalid recipe trust signature: \(detail)"
        case .thresholdNotMet(let detail): return "Recipe trust threshold was not met: \(detail)"
        case .commandFailed(let detail): return "External signing command failed: \(detail)"
        }
    }
}

public enum RecipeTrustRole: String, Codable, CaseIterable, Hashable, Sendable {
    case reviewer
    case maintainer
}

public struct RecipeTrustIdentity: Codable, Hashable, Sendable {
    public let id: String
    public let sshPublicKey: String
    public let roles: [RecipeTrustRole]
    public let validAfter: Date?
    public let validUntil: Date?
    public let revokedAt: Date?

    public init(
        id: String,
        sshPublicKey: String,
        roles: [RecipeTrustRole],
        validAfter: Date? = nil,
        validUntil: Date? = nil,
        revokedAt: Date? = nil
    ) {
        self.id = id
        self.sshPublicKey = sshPublicKey
        self.roles = Array(Set(roles)).sorted { $0.rawValue < $1.rawValue }
        self.validAfter = validAfter
        self.validUntil = validUntil
        self.revokedAt = revokedAt
    }
}

public struct RecipeTrustRequirements: Codable, Hashable, Sendable {
    public let candidateReviewerSignatures: Int
    public let admissionMaintainerSignatures: Int
    public let registryMaintainerSignatures: Int
    public let requireSignedGitCommit: Bool?
    public let maximumCandidateApprovalLifetimeSeconds: Int?

    public init(
        candidateReviewerSignatures: Int = 1,
        admissionMaintainerSignatures: Int = 1,
        registryMaintainerSignatures: Int = 1,
        requireSignedGitCommit: Bool = false,
        maximumCandidateApprovalLifetimeSeconds: Int = 2_592_000
    ) {
        self.candidateReviewerSignatures = candidateReviewerSignatures
        self.admissionMaintainerSignatures = admissionMaintainerSignatures
        self.registryMaintainerSignatures = registryMaintainerSignatures
        self.requireSignedGitCommit = requireSignedGitCommit
        self.maximumCandidateApprovalLifetimeSeconds = maximumCandidateApprovalLifetimeSeconds
    }

    public var candidateApprovalLifetimeSeconds: Int {
        maximumCandidateApprovalLifetimeSeconds ?? 2_592_000
    }
}

public struct RecipeTrustPolicy: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-trust-policy"

    public let schema: Int
    public let format: String
    public let repositoryIdentity: String
    public let identities: [RecipeTrustIdentity]
    public let requirements: RecipeTrustRequirements

    public init(
        repositoryIdentity: String,
        identities: [RecipeTrustIdentity],
        requirements: RecipeTrustRequirements = RecipeTrustRequirements()
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.repositoryIdentity = repositoryIdentity
        self.identities = identities.sorted { $0.id < $1.id }
        self.requirements = requirements
    }

    public static func discover(in projectRoot: URL) throws -> (RecipeTrustPolicy, Data, URL) {
        let url = projectRoot.appendingPathComponent(".swiftassist/recipe-trust-policy.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RecipeTrustError.missingPolicy
        }
        var cursor = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        for component in [".swiftassist", "recipe-trust-policy.json"] {
            cursor.appendPathComponent(component)
            let values = try cursor.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw RecipeTrustError.invalidDocument("trust policy path contains a symlink")
            }
        }
        let (policy, data): (RecipeTrustPolicy, Data) = try TrustedJSON.load(from: url)
        try policy.validate()
        return (policy, data, url)
    }

    public func validate() throws {
        guard schema == Self.currentSchema, format == Self.formatIdentifier,
              !repositoryIdentity.isEmpty, repositoryIdentity.utf8.count <= 256,
              repositoryIdentity.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }),
              !identities.isEmpty,
              identities.count <= 128,
              Set(identities.map(\.id)).count == identities.count,
              identities == identities.sorted(by: { $0.id < $1.id }) else {
            throw RecipeTrustError.invalidDocument("policy identity or schema is invalid")
        }
        let counts = requirements
        guard counts.candidateReviewerSignatures > 0,
              counts.admissionMaintainerSignatures > 0,
              counts.registryMaintainerSignatures > 0,
              counts.candidateReviewerSignatures <= 16,
              counts.admissionMaintainerSignatures <= 16,
              counts.registryMaintainerSignatures <= 16,
              (60...31_536_000).contains(counts.candidateApprovalLifetimeSeconds) else {
            throw RecipeTrustError.invalidDocument(
                "signature thresholds or the candidate approval lifetime are outside supported bounds"
            )
        }
        for identity in identities {
            guard RecipeTrustValidation.portableIdentifier(identity.id),
                  !identity.roles.isEmpty,
                  identity.roles == Array(Set(identity.roles)).sorted(by: { $0.rawValue < $1.rawValue }),
                  identity.sshPublicKey.utf8.count <= 2_048,
                  !identity.sshPublicKey.contains("\n"),
                  !identity.sshPublicKey.contains("\r"),
                  identity.sshPublicKey.hasPrefix("ssh-") ||
                    identity.sshPublicKey.hasPrefix("sk-ssh-") else {
                throw RecipeTrustError.invalidDocument("identity '\(identity.id)' is invalid")
            }
            if let validAfter = identity.validAfter, let validUntil = identity.validUntil,
               validAfter >= validUntil {
                throw RecipeTrustError.invalidDocument("identity '\(identity.id)' validity interval is invalid")
            }
            if let revokedAt = identity.revokedAt, let validAfter = identity.validAfter,
               revokedAt < validAfter {
                throw RecipeTrustError.invalidDocument("identity '\(identity.id)' was revoked before becoming valid")
            }
        }
        let reviewers = identities.filter { $0.roles.contains(.reviewer) }.count
        let maintainers = identities.filter { $0.roles.contains(.maintainer) }.count
        guard reviewers >= counts.candidateReviewerSignatures,
              maintainers >= counts.admissionMaintainerSignatures,
              maintainers >= counts.registryMaintainerSignatures else {
            throw RecipeTrustError.invalidDocument("a threshold exceeds the configured role membership")
        }
    }

    public var sha256: String { (try? TrustedJSON.sha256(self)) ?? "" }

    public func validateGitTrust(in projectRoot: URL) throws {
        guard requirements.requireSignedGitCommit == true else { return }
        let process = Process()
        let error = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", projectRoot.path, "verify-commit", "HEAD"]
        process.standardError = error
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw RecipeTrustError.invalidSignature(
                "the current Git commit does not satisfy required signature verification: " +
                    String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            )
        }
    }
}

public struct RecipeTrustSignature: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-trust-signature"

    public let schema: Int
    public let format: String
    public let signer: String
    public let namespace: String
    public let payloadSHA256: String
    public let algorithm: String
    public let signatureBase64: String

    public init(
        signer: String,
        namespace: String,
        payloadSHA256: String,
        signatureBase64: String
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.signer = signer
        self.namespace = namespace
        self.payloadSHA256 = payloadSHA256
        self.algorithm = "ssh-signature"
        self.signatureBase64 = signatureBase64
    }
}

public enum RecipeTrustSigner {
    public static func sign<T: Encodable>(
        _ payload: T,
        namespace: String,
        identity: String,
        keyURL: URL
    ) throws -> RecipeTrustSignature {
        let data = try TrustedJSON.canonicalData(payload)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-sign-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payloadURL = directory.appendingPathComponent("payload.json")
        try data.write(to: payloadURL, options: .atomic)
        let result = try run(
            executable: "/usr/bin/ssh-keygen",
            arguments: ["-Y", "sign", "-f", keyURL.path, "-n", namespace, payloadURL.path]
        )
        guard result.status == 0 else {
            throw RecipeTrustError.commandFailed(result.error)
        }
        let signatureURL = URL(fileURLWithPath: payloadURL.path + ".sig")
        let signature = try Data(contentsOf: signatureURL)
        return RecipeTrustSignature(
            signer: identity,
            namespace: namespace,
            payloadSHA256: SHA256Digest.hexDigest(data),
            signatureBase64: signature.base64EncodedString()
        )
    }

    public static func verify<T: Encodable>(
        _ signatures: [RecipeTrustSignature],
        payload: T,
        namespace: String,
        requiredRole: RecipeTrustRole,
        minimumSignatures: Int,
        policy: RecipeTrustPolicy,
        verificationDate: Date = Date()
    ) throws {
        let data = try TrustedJSON.canonicalData(payload)
        let digest = SHA256Digest.hexDigest(data)
        let unique = Dictionary(grouping: signatures, by: \.signer)
        guard unique.count == signatures.count else {
            throw RecipeTrustError.invalidSignature("the same identity signed more than once")
        }
        var accepted: Set<String> = []
        for signature in signatures {
            guard signature.schema == RecipeTrustSignature.currentSchema,
                  signature.format == RecipeTrustSignature.formatIdentifier,
                  signature.algorithm == "ssh-signature",
                  signature.namespace == namespace,
                  signature.payloadSHA256 == digest,
                  signature.signatureBase64.utf8.count <= 16_384,
                  let identity = policy.identities.first(where: { $0.id == signature.signer }) else {
                throw RecipeTrustError.invalidSignature("signature metadata or payload binding is stale")
            }
            guard identity.roles.contains(requiredRole) else {
                throw RecipeTrustError.unauthorizedRole("\(identity.id) is not a \(requiredRole.rawValue)")
            }
            guard identity.validAfter.map({ verificationDate >= $0 }) ?? true,
                  identity.validUntil.map({ verificationDate <= $0 }) ?? true,
                  identity.revokedAt.map({ verificationDate < $0 }) ?? true else {
                throw RecipeTrustError.invalidSignature("identity \(identity.id) is not valid at verification time")
            }
            try verifySSH(signature, payload: data, identity: identity, namespace: namespace)
            accepted.insert(identity.id)
        }
        guard accepted.count >= minimumSignatures else {
            throw RecipeTrustError.thresholdNotMet(
                "requires \(minimumSignatures) distinct \(requiredRole.rawValue) signature(s), found \(accepted.count)"
            )
        }
    }

    private static func verifySSH(
        _ signature: RecipeTrustSignature,
        payload: Data,
        identity: RecipeTrustIdentity,
        namespace: String
    ) throws {
        guard let signatureData = Data(base64Encoded: signature.signatureBase64) else {
            throw RecipeTrustError.invalidSignature("signature is not valid base64")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-verify-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let allowed = directory.appendingPathComponent("allowed_signers")
        let signatureURL = directory.appendingPathComponent("payload.sig")
        try Data("\(identity.id) \(identity.sshPublicKey)\n".utf8).write(to: allowed)
        try signatureData.write(to: signatureURL)
        let result = try run(
            executable: "/usr/bin/ssh-keygen",
            arguments: [
                "-Y", "verify", "-f", allowed.path, "-I", identity.id,
                "-n", namespace, "-s", signatureURL.path,
            ],
            input: payload
        )
        guard result.status == 0 else {
            throw RecipeTrustError.invalidSignature(result.error)
        }
    }

    private static func run(
        executable: String,
        arguments: [String],
        input: Data? = nil
    ) throws -> (status: Int32, output: String, error: String) {
        let process = Process()
        let output = Pipe()
        let error = Pipe()
        let inputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = error
        if input != nil { process.standardInput = inputPipe }
        try process.run()
        if let input {
            inputPipe.fileHandleForWriting.write(input)
            try inputPipe.fileHandleForWriting.close()
        }
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
            String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        )
    }
}

public enum TrustedJSON {
    public static func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    public static func sha256<T: Encodable>(_ value: T) throws -> String {
        SHA256Digest.hexDigest(try canonicalData(value))
    }

    public static func load<T: Codable>(from url: URL) throws -> (T, Data) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw RecipeTrustError.invalidDocument("document must be a regular non-symlink file")
        }
        let data: Data
        do {
            data = try BoundedFileReader.read(from: url, maximumBytes: 2_000_000)
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw RecipeTrustError.invalidDocument("document exceeds 2 MB")
        } catch let error as BoundedFileReadError {
            throw RecipeTrustError.invalidDocument(error.localizedDescription)
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw RecipeTrustError.invalidDocument("document is not valid UTF-8")
        }
        // Yams rejects duplicate mapping keys recursively. Running its parser
        // before JSONDecoder prevents ambiguous signed JSON interpretations.
        _ = try Yams.load(yaml: source)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let value = try decoder.decode(T.self, from: data)
        let canonical = try canonicalData(value)
        let suppliedObject = try JSONSerialization.jsonObject(with: data)
        let canonicalObject = try JSONSerialization.jsonObject(with: canonical)
        try rejectUnknownKeys(suppliedObject, canonical: canonicalObject, path: "")
        return (value, data)
    }

    private static func rejectUnknownKeys(_ supplied: Any, canonical: Any, path: String) throws {
        if let supplied = supplied as? [String: Any], let canonical = canonical as? [String: Any] {
            let unknown = Set(supplied.keys).subtracting(canonical.keys)
            if let key = unknown.sorted().first {
                throw RecipeTrustError.invalidDocument(
                    "unknown key '\(path.isEmpty ? key : path + "." + key)'"
                )
            }
            for key in supplied.keys.sorted() {
                if let suppliedValue = supplied[key], let canonicalValue = canonical[key] {
                    try rejectUnknownKeys(
                        suppliedValue,
                        canonical: canonicalValue,
                        path: path.isEmpty ? key : path + "." + key
                    )
                }
            }
        } else if let supplied = supplied as? [Any], let canonical = canonical as? [Any],
                  supplied.count == canonical.count {
            for index in supplied.indices {
                try rejectUnknownKeys(supplied[index], canonical: canonical[index], path: "\(path)[\(index)]")
            }
        }
    }
}

private enum RecipeTrustValidation {
    static func portableIdentifier(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count),
              let first = value.utf8.first,
              let last = value.utf8.last,
              alphaNumeric(first), alphaNumeric(last) else { return false }
        return value.utf8.allSatisfy {
            alphaNumeric($0) || $0 == 45 || $0 == 46 || $0 == 58 || $0 == 95
        }
    }

    private static func alphaNumeric(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}
