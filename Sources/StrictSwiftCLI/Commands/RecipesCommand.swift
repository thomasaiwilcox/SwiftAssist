import ArgumentParser
import Foundation
import SwiftAssistCore

struct RecipesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recipes",
        abstract: "Validate, admit and govern signed repository-owned declarative recipes",
        subcommands: [
            RecipesValidateCommand.self,
            RecipesAdmitCommand.self,
            RecipesPublishCommand.self,
            RecipesDeprecateCommand.self,
            RecipesRevokeCommand.self,
            RecipesRegistryCommand.self,
        ]
    )
}

private struct RecipesValidateCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "validate",
        abstract: "Run the complete declarative recipe acceptance bundle without changing trust state"
    )
    @Argument var package: String

    func run() async throws {
        let root = recipesRoot()
        let loaded = try recipesLoadPackage(package, root: root)
        let scenarioSHA = try await DeclarativeRecipeAcceptance.validate(
            packageURL: loaded.url,
            manifest: loaded.manifest
        )
        print("Validated \(loaded.manifest.descriptor.versionedID)")
        print("Manifest SHA-256: \(try SHA256Digest.hexDigest(contentsOf: loaded.manifestURL))")
        print("Scenario bundle SHA-256: \(scenarioSHA)")
    }
}

private struct RecipesAdmitCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "admit",
        abstract: "Validate and sign an immutable recipe admission record"
    )
    @Argument var package: String
    @Option(name: .long, help: "Signed candidate approval JSON") var approval: String
    @Option(name: .long, parsing: .unconditionalSingleValue, help: "identity=SSH_PRIVATE_KEY_PATH; repeat to satisfy the threshold")
    var signer: [String] = []
    @Option(name: .long) var output: String?

    func run() async throws {
        let root = recipesRoot()
        let loaded = try recipesLoadPackage(package, root: root)
        let scenarioSHA = try await DeclarativeRecipeAcceptance.validate(
            packageURL: loaded.url,
            manifest: loaded.manifest
        )
        let (policy, _, _) = try RecipeTrustPolicy.discover(in: root)
        try policy.validateGitTrust(in: root)
        let approvalURL = try recipesTrustedFile(
            approval,
            beneath: ".swiftassist/opportunities/approvals",
            root: root
        )
        let (approvalValue, approvalData): (RecipeCandidateApproval, Data) = try TrustedJSON.load(from: approvalURL)
        try approvalValue.validate(policy: policy)
        guard approvalValue.payload.candidateAssessmentSHA256 == loaded.manifest.candidateAssessmentSHA256 else {
            throw RecipeTrustError.invalidDocument("approval does not bind the manifest candidate assessment")
        }
        let manifestSHA256 = try SHA256Digest.hexDigest(contentsOf: loaded.manifestURL)
        let payload = RecipeAdmissionPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            recipe: loaded.manifest.descriptor.versionedID,
            manifestSHA256: manifestSHA256,
            scenarioBundleSHA256: scenarioSHA,
            candidateApprovalSHA256: SHA256Digest.hexDigest(approvalData),
            admittedAt: Date()
        )
        let signatures = try recipesSignatures(
            signer,
            payload: payload,
            namespace: "swiftassist-recipe-admission",
            root: root
        )
        let record = RecipeAdmissionRecord(payload: payload, signatures: signatures)
        try record.validate(policy: policy)
        let outputURL = output.map { recipesResolve($0, root: root) } ?? root.appendingPathComponent(
            ".swiftassist/recipes/admissions/\(loaded.manifest.descriptor.versionedID).json"
        )
        try recipesValidateOutput(
            outputURL,
            beneath: ".swiftassist/recipes/admissions",
            root: root
        )
        try recipesWriteImmutable(record, to: outputURL, root: root)
        print("Admitted \(loaded.manifest.descriptor.versionedID): \(try TrustedRecipePath.relative(outputURL, to: root))")
    }
}

private struct RecipesPublishCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "publish",
        abstract: "Publish one admitted recipe in a signed, chained registry version"
    )
    @Argument var package: String
    @Option(name: .long) var admission: String
    @Option(name: .long) var approval: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        let root = recipesRoot()
        let loaded = try recipesLoadPackage(package, root: root)
        let admissionURL = try recipesTrustedFile(
            admission,
            beneath: ".swiftassist/recipes/admissions",
            root: root
        )
        let approvalURL = try recipesTrustedFile(
            approval,
            beneath: ".swiftassist/opportunities/approvals",
            root: root
        )
        let (policy, _, _) = try RecipeTrustPolicy.discover(in: root)
        try policy.validateGitTrust(in: root)
        let (admissionValue, admissionData): (RecipeAdmissionRecord, Data) = try TrustedJSON.load(from: admissionURL)
        let (approvalValue, approvalData): (RecipeCandidateApproval, Data) = try TrustedJSON.load(from: approvalURL)
        try admissionValue.validate(policy: policy)
        try approvalValue.validate(policy: policy)
        let manifestSHA256 = try SHA256Digest.hexDigest(contentsOf: loaded.manifestURL)
        let scenarioSHA = try DeclarativeRecipeScenarioBundle.sha256(
            at: loaded.url.appendingPathComponent("Scenarios")
        )
        let approvalSHA = SHA256Digest.hexDigest(approvalData)
        guard admissionValue.payload.recipe == loaded.manifest.descriptor.versionedID,
              admissionValue.payload.manifestSHA256 == manifestSHA256,
              admissionValue.payload.scenarioBundleSHA256 == scenarioSHA,
              admissionValue.payload.candidateApprovalSHA256 == approvalSHA else {
            throw RecipeTrustError.invalidDocument("admission does not bind the supplied package and approval")
        }
        let entry = TrustedRecipeRegistryEntry(
            recipe: loaded.manifest.descriptor.versionedID,
            packagePath: try TrustedRecipePath.relative(loaded.url, to: root),
            manifestSHA256: admissionValue.payload.manifestSHA256,
            scenarioBundleSHA256: scenarioSHA,
            admissionPath: try TrustedRecipePath.relative(admissionURL, to: root),
            admissionSHA256: SHA256Digest.hexDigest(admissionData),
            candidateApprovalPath: try TrustedRecipePath.relative(approvalURL, to: root),
            candidateApprovalSHA256: approvalSHA,
            publishedAt: Date()
        )
        let current = try recipesCurrentRegistry(root: root, policy: policy)
        guard !current.payload.entries.contains(where: { $0.recipe == entry.recipe }) else {
            throw RecipeTrustError.invalidDocument("recipe already has a registry entry; publish a new recipe version")
        }
        try recipesPublishRegistry(
            entries: current.payload.entries + [entry],
            previous: current.existing,
            policy: policy,
            signers: signer,
            root: root
        )
        print("Published \(entry.recipe) in trusted registry version \(current.payload.version + 1).")
    }
}

private struct RecipesDeprecateCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "deprecate")
    @Argument var recipe: String
    @Option(name: .long) var reason: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []
    func run() throws { try recipesChangeStatus(recipe: recipe, status: .deprecated, reason: reason, signers: signer) }
}

private struct RecipesRevokeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "revoke")
    @Argument var recipe: String
    @Option(name: .long) var reason: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []
    func run() throws { try recipesChangeStatus(recipe: recipe, status: .revoked, reason: reason, signers: signer) }
}

private struct RecipesRegistryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "registry",
        abstract: "Verify and inspect the active signed registry"
    )
    func run() throws {
        let root = recipesRoot()
        let registry = try TransformationRegistry.discover(in: root)
        let current = try TrustedRecipeRegistryLoader.loadDocument(in: root)
        print("Trusted custom registry: \(current == nil ? "absent" : "valid")")
        print("Executable registry SHA-256: \(registry.fingerprint)")
        for descriptor in registry.descriptors { print("  - \(descriptor.versionedID)") }
    }
}

private func recipesChangeStatus(
    recipe: String,
    status: TrustedRecipeStatus,
    reason: String,
    signers: [String]
) throws {
    let root = recipesRoot()
    let (policy, _, _) = try RecipeTrustPolicy.discover(in: root)
    try policy.validateGitTrust(in: root)
    let current = try recipesCurrentRegistry(root: root, policy: policy)
    guard current.existing != nil else {
        throw RecipeTrustError.invalidDocument("there is no registry to update")
    }
    guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reason.utf8.count <= 2_048 else {
        throw RecipeTrustError.invalidDocument("status reason must contain 1...2048 bytes")
    }
    var found = false
    let entries = current.payload.entries.map { entry -> TrustedRecipeRegistryEntry in
        guard entry.recipe == recipe else { return entry }
        found = true
        if entry.status == .revoked {
            return entry
        }
        return TrustedRecipeRegistryEntry(
            recipe: entry.recipe,
            packagePath: entry.packagePath,
            manifestSHA256: entry.manifestSHA256,
            scenarioBundleSHA256: entry.scenarioBundleSHA256,
            admissionPath: entry.admissionPath,
            admissionSHA256: entry.admissionSHA256,
            candidateApprovalPath: entry.candidateApprovalPath,
            candidateApprovalSHA256: entry.candidateApprovalSHA256,
            status: status,
            statusReason: reason,
            publishedAt: entry.publishedAt,
            statusChangedAt: Date()
        )
    }
    guard found else { throw RecipeTrustError.invalidDocument("recipe is absent from the registry") }
    guard let existing = current.payload.entries.first(where: { $0.recipe == recipe }),
          existing.status != .revoked,
          existing.status != status else {
        throw RecipeTrustError.invalidDocument("requested status transition is redundant or follows revocation")
    }
    try recipesPublishRegistry(
        entries: entries,
        previous: current.existing,
        policy: policy,
        signers: signers,
        root: root
    )
    print("\(status.rawValue.capitalized) \(recipe) in a new signed registry version.")
}

private func recipesCurrentRegistry(
    root: URL,
    policy: RecipeTrustPolicy
) throws -> (payload: TrustedRecipeRegistryPayload, existing: (TrustedRecipeRegistryDocument, Data)?) {
    if let existing = try TrustedRecipeRegistryLoader.loadDocument(in: root) {
        _ = try TransformationRegistry.discover(in: root)
        try existing.0.validate(policy: policy)
        return (existing.0.payload, existing)
    }
    return (
        TrustedRecipeRegistryPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            version: 0,
            previousRegistrySHA256: nil,
            publishedAt: Date(timeIntervalSince1970: 0),
            entries: []
        ),
        nil
    )
}

private func recipesPublishRegistry(
    entries: [TrustedRecipeRegistryEntry],
    previous: (TrustedRecipeRegistryDocument, Data)?,
    policy: RecipeTrustPolicy,
    signers: [String],
    root: URL
) throws {
    let payload = TrustedRecipeRegistryPayload(
        repositoryIdentity: policy.repositoryIdentity,
        trustPolicySHA256: policy.sha256,
        version: (previous?.0.payload.version ?? 0) + 1,
        previousRegistrySHA256: previous.map { SHA256Digest.hexDigest($0.1) },
        publishedAt: Date(),
        entries: entries
    )
    let signatures = try recipesSignatures(
        signers,
        payload: payload,
        namespace: "swiftassist-recipe-registry",
        root: root
    )
    let document = TrustedRecipeRegistryDocument(payload: payload, signatures: signatures)
    try document.validate(policy: policy)
    _ = try TrustedRecipeRegistryLoader.validate(document: document, in: root, policy: policy)
    let data = try recipesJSONData(document)
    let hash = SHA256Digest.hexDigest(data)
    let history = root.appendingPathComponent(
        ".swiftassist/recipes/registry/registry-v\(payload.version)-\(hash).json"
    )
    try recipesWriteImmutableData(data, to: history, root: root)
    let current = root.appendingPathComponent(TrustedRecipeRegistryLoader.registryPath)
    try recipesValidateOutput(
        current,
        beneath: ".swiftassist/recipes",
        root: root
    )
    try FileManager.default.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: current, options: Data.WritingOptions.atomic)
}

private func recipesSignatures<T: Encodable>(
    _ values: [String],
    payload: T,
    namespace: String,
    root: URL
) throws -> [RecipeTrustSignature] {
    try values.map { value in
        guard let separator = value.firstIndex(of: "="),
              separator != value.startIndex,
              separator != value.index(before: value.endIndex) else {
            throw ValidationError("--signer must be identity=SSH_PRIVATE_KEY_PATH")
        }
        let identity = String(value[..<separator])
        let keyPath = String(value[value.index(after: separator)...])
        return try RecipeTrustSigner.sign(
            payload,
            namespace: namespace,
            identity: identity,
            keyURL: recipesResolve(keyPath, root: root)
        )
    }
}

private struct RecipesLoadedPackage {
    let url: URL
    let manifestURL: URL
    let manifest: DeclarativeRecipeManifest
}

private func recipesLoadPackage(_ path: String, root: URL) throws -> RecipesLoadedPackage {
    let url = try recipesPackageURL(path, root: root)
    let manifestURL = url.appendingPathComponent("recipe.json")
    return RecipesLoadedPackage(
        url: url,
        manifestURL: manifestURL,
        manifest: try DeclarativeRecipeManifest.load(from: manifestURL)
    )
}

private func recipesPackageURL(_ path: String, root: URL) throws -> URL {
    let unresolved = recipesResolve(path, root: root).standardizedFileURL
    guard unresolved.path.hasPrefix(root.standardizedFileURL.path + "/") else {
        throw ValidationError("Recipe packages must be beneath .swiftassist/recipes/packages.")
    }
    let relative = String(unresolved.path.dropFirst(root.standardizedFileURL.path.count + 1))
    guard relative.hasPrefix(".swiftassist/recipes/packages/") else {
        throw ValidationError("Recipe packages must be beneath .swiftassist/recipes/packages.")
    }
    return try TrustedRecipePath.resolve(relative, in: root, directory: true)
}

private func recipesTrustedFile(
    _ path: String,
    beneath admittedRoot: String,
    root: URL
) throws -> URL {
    let unresolved = recipesResolve(path, root: root).standardizedFileURL
    guard unresolved.path.hasPrefix(root.standardizedFileURL.path + "/") else {
        throw ValidationError("Trusted recipe artifacts must be inside the repository.")
    }
    let relative = String(unresolved.path.dropFirst(root.standardizedFileURL.path.count + 1))
    guard relative.hasPrefix(admittedRoot + "/") else {
        throw ValidationError("Trusted recipe artifact must be beneath \(admittedRoot).")
    }
    return try TrustedRecipePath.resolve(relative, in: root)
}

private func recipesWriteImmutable<T: Encodable>(_ value: T, to url: URL, root: URL) throws {
    try recipesWriteImmutableData(try recipesJSONData(value), to: url, root: root)
}

private func recipesWriteImmutableData(_ data: Data, to url: URL, root: URL) throws {
    try recipesValidateOutput(url, beneath: ".swiftassist", root: root)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: url.path) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw RecipeTrustError.invalidDocument("immutable artifact is not a regular non-symlink file")
        }
        guard try FileContentVerifier.contentsOfFile(at: url, equalTo: data) else {
            throw RecipeTrustError.invalidDocument("immutable artifact already exists with different bytes")
        }
        return
    }
    let staging = url.deletingLastPathComponent().appendingPathComponent(
        ".\(url.lastPathComponent).\(UUID().uuidString).staging"
    )
    defer {
        // best-effort: the unique staging inode is never a trusted recipe artifact
        try? FileManager.default.removeItem(at: staging)
    }
    try data.write(to: staging, options: .atomic)
    do {
        try FileManager.default.linkItem(at: staging, to: url)
    } catch CocoaError.fileWriteFileExists {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              try FileContentVerifier.contentsOfFile(at: url, equalTo: data) else {
            throw RecipeTrustError.invalidDocument(
                "immutable artifact was concurrently published with different bytes"
            )
        }
    }
}

private func recipesValidateOutput(
    _ url: URL,
    beneath admittedRoot: String,
    root: URL
) throws {
    let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
    let unresolved = url.standardizedFileURL
    guard unresolved.path.hasPrefix(canonicalRoot.path + "/") else {
        throw ValidationError("Output must be within the repository.")
    }
    let relative = String(unresolved.path.dropFirst(canonicalRoot.path.count + 1))
    guard relative == admittedRoot || relative.hasPrefix(admittedRoot + "/") else {
        throw ValidationError("Output must be beneath \(admittedRoot).")
    }
    var cursor = canonicalRoot
    for component in relative.split(separator: "/").dropLast() {
        cursor.appendPathComponent(String(component))
        guard FileManager.default.fileExists(atPath: cursor.path) else { break }
        let values = try cursor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw ValidationError("Output parent is not a regular repository directory.")
        }
    }
    if (try? FileManager.default.destinationOfSymbolicLink(atPath: unresolved.path)) != nil {
        throw ValidationError("Existing output is a repository symlink.")
    }
    if FileManager.default.fileExists(atPath: unresolved.path) {
        let values = try unresolved.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        )
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ValidationError("Existing output is not a regular repository file.")
        }
    }
}

private func recipesJSONData<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(value)
}

private func recipesRoot() -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
}

private func recipesResolve(_ path: String, root: URL) -> URL {
    URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
}
