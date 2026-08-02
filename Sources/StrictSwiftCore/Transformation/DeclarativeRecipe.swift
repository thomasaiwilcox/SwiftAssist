import Foundation

public enum DeclarativeRecipeError: Error, LocalizedError, Equatable {
    case invalidManifest(String)
    case incompleteManifest
    case invalidTemplate(String)
    case missingIntentValue(String)
    case invalidScenario(String)
    case untrustedRegistry(String)

    public var errorDescription: String? {
        switch self {
        case .invalidManifest(let detail): return "Invalid declarative recipe: \(detail)"
        case .incompleteManifest: return "The declarative recipe scaffold is still marked incomplete."
        case .invalidTemplate(let detail): return "Invalid declarative recipe template: \(detail)"
        case .missingIntentValue(let path): return "Declarative recipe intent value '\(path)' is missing."
        case .invalidScenario(let detail): return "Invalid declarative recipe scenario: \(detail)"
        case .untrustedRegistry(let detail): return "Untrusted recipe registry: \(detail)"
        }
    }
}

public enum DeclarativeRecipeBindingEncoding: String, Codable, CaseIterable, Hashable, Sendable {
    case swiftIdentifier = "swift-identifier"
    case swiftStringLiteral = "swift-string-literal"
    case pathComponent = "path-component"
    case allowedValue = "allowed-value"
}

public struct DeclarativeRecipeBinding: Codable, Hashable, Sendable {
    public let token: String
    public let intentPath: String
    public let encoding: DeclarativeRecipeBindingEncoding

    public init(token: String, intentPath: String, encoding: DeclarativeRecipeBindingEncoding) {
        self.token = token
        self.intentPath = intentPath
        self.encoding = encoding
    }
}

public struct DeclarativeRecipeOperationTemplate: Codable, Hashable, Sendable {
    public let kind: TransformationOperationKind
    public let pathTemplate: String
    public let contentTemplate: String?
    public let bindings: [DeclarativeRecipeBinding]
    public let affectedSymbols: [String]

    public init(
        kind: TransformationOperationKind,
        pathTemplate: String,
        contentTemplate: String?,
        bindings: [DeclarativeRecipeBinding],
        affectedSymbols: [String] = []
    ) {
        self.kind = kind
        self.pathTemplate = pathTemplate
        self.contentTemplate = contentTemplate
        self.bindings = bindings.sorted { $0.token < $1.token }
        self.affectedSymbols = affectedSymbols.sorted()
    }
}

public struct DeclarativeRecipeManifest: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-declarative-recipe"

    public let schema: Int
    public let format: String
    public let incomplete: Bool
    public let candidateAssessmentSHA256: String
    public let descriptor: TransformationDescriptor
    public let operations: [DeclarativeRecipeOperationTemplate]
    public let introducedTypes: Int
    public let introducedProtocols: Int

    public init(
        incomplete: Bool,
        candidateAssessmentSHA256: String,
        descriptor: TransformationDescriptor,
        operations: [DeclarativeRecipeOperationTemplate],
        introducedTypes: Int = 0,
        introducedProtocols: Int = 0
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.incomplete = incomplete
        self.candidateAssessmentSHA256 = candidateAssessmentSHA256
        self.descriptor = descriptor
        self.operations = operations
        self.introducedTypes = introducedTypes
        self.introducedProtocols = introducedProtocols
    }

    public static func load(from url: URL, allowIncomplete: Bool = false) throws -> DeclarativeRecipeManifest {
        let (value, _): (DeclarativeRecipeManifest, Data) = try TrustedJSON.load(from: url)
        try value.validate(allowIncomplete: allowIncomplete)
        return value
    }

    public func validate(allowIncomplete: Bool = false) throws {
        guard schema == Self.currentSchema, format == Self.formatIdentifier else {
            throw DeclarativeRecipeError.invalidManifest("unsupported schema or format")
        }
        if incomplete {
            guard allowIncomplete else { throw DeclarativeRecipeError.incompleteManifest }
            guard SHA256Digest.isCanonicalHexDigest(candidateAssessmentSHA256),
                  descriptor.version > 0,
                  descriptor.id.range(
                    of: "^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$",
                    options: .regularExpression
                  ) != nil else {
                throw DeclarativeRecipeError.invalidManifest("incomplete scaffold identity is invalid")
            }
            return
        }
        let budgets = descriptor.architectureBudgets
        guard SHA256Digest.isCanonicalHexDigest(candidateAssessmentSHA256),
              descriptor.id.range(of: "^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$", options: .regularExpression) != nil,
              descriptor.version > 0,
              !descriptor.title.isEmpty, descriptor.title.utf8.count <= 256,
              !descriptor.summary.isEmpty, descriptor.summary.utf8.count <= 2_048,
              descriptor.intentExample.utf8.count <= 16_384,
              descriptor.transformationClass != .semanticJudgement,
              descriptor.intentSchema.rejectsUnknownKeys,
              !descriptor.supportedOwnershipModes.isEmpty,
              !descriptor.supportedSourceRoles.isEmpty,
              !descriptor.supportedOwnershipModes.contains(.buildGenerated),
              descriptor.verificationContract.recipeVerifier == "external-declarative-output",
              descriptor.verificationContract.requiresParse,
              descriptor.verificationContract.requiresBuild,
              descriptor.verificationContract.requiresTests,
              descriptor.verificationContract.requiresIdempotence,
              [.equivalent, .additive].contains(descriptor.verificationContract.changeContract),
              descriptor.compatibilityAliases.isEmpty,
              introducedTypes >= 0, introducedTypes <= budgets.maximumTypesIntroduced,
              introducedProtocols >= 0, introducedProtocols <= budgets.maximumProtocolsIntroduced,
              budgets.maximumFilesCreated >= 0,
              budgets.maximumGeneratedLines >= 0,
              budgets.maximumGeneratedBytes >= 0,
              budgets.maximumPublicAPIGrowth >= 0,
              !operations.isEmpty,
              operations.count <= 32 else {
            throw DeclarativeRecipeError.invalidManifest(
                "manifest requires a non-T3 strict descriptor, exact verifier, parse/build/test/idempotence, and 1...32 operations"
            )
        }
        try validateFields(descriptor.intentSchema.fields, path: "intent", depth: 0)
        var paths: Set<String> = []
        for operation in operations {
            try validate(operation)
            guard paths.insert(operation.pathTemplate).inserted else {
                throw DeclarativeRecipeError.invalidManifest("duplicate operation path template")
            }
        }
        if descriptor.verificationContract.changeContract == .equivalent,
           operations.contains(where: { $0.kind != .replace }) {
            throw DeclarativeRecipeError.invalidManifest("equivalent declarative recipes may only replace existing files")
        }
        if descriptor.verificationContract.changeContract == .additive,
           operations.contains(where: { $0.kind == .delete }) {
            throw DeclarativeRecipeError.invalidManifest("additive declarative recipes may not delete files")
        }
    }

    private func validate(_ operation: DeclarativeRecipeOperationTemplate) throws {
        guard operation.pathTemplate.utf8.count <= 1_024,
              operation.pathTemplate.hasSuffix(".swift"),
              (operation.contentTemplate?.utf8.count ?? 0) <= 256_000,
              (operation.kind == .delete) == (operation.contentTemplate == nil),
              Set(operation.bindings.map(\.token)).count == operation.bindings.count,
              operation.bindings == operation.bindings.sorted(by: { $0.token < $1.token }),
              operation.affectedSymbols.count <= 64,
              operation.affectedSymbols == operation.affectedSymbols.sorted(),
              operation.affectedSymbols.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }),
              !operation.pathTemplate.hasPrefix("/"),
              !operation.pathTemplate.hasPrefix("~"),
              !operation.pathTemplate.split(separator: "/").contains("..") else {
            throw DeclarativeRecipeError.invalidTemplate("operation content, path, kind, or bindings are invalid")
        }
        let pathTokens = Self.tokens(in: operation.pathTemplate)
        let contentTokens = Self.tokens(in: operation.contentTemplate ?? "")
        let declared = Set(operation.bindings.map(\.token))
        guard pathTokens.union(contentTokens) == declared else {
            throw DeclarativeRecipeError.invalidTemplate("every template token must be declared and used")
        }
        for binding in operation.bindings {
            guard binding.token.range(of: "^[A-Z][A-Z0-9_]{0,63}$", options: .regularExpression) != nil,
                  let field = descriptor.intentSchema.field(at: binding.intentPath),
                  field.kind == .string else {
                throw DeclarativeRecipeError.invalidTemplate("binding '\(binding.token)' is invalid or names an undeclared intent field")
            }
            if pathTokens.contains(binding.token), binding.encoding != .pathComponent,
               binding.encoding != .allowedValue {
                throw DeclarativeRecipeError.invalidTemplate("path token '\(binding.token)' has an unsafe encoding")
            }
            if contentTokens.contains(binding.token), binding.encoding == .pathComponent {
                throw DeclarativeRecipeError.invalidTemplate(
                    "path-component token '\(binding.token)' cannot be interpolated into Swift source"
                )
            }
            if binding.encoding == .allowedValue {
                guard !field.allowedStringValues.isEmpty else {
                    throw DeclarativeRecipeError.invalidTemplate("allowed-value requires a non-empty schema enum")
                }
            }
        }
    }

    private func validateFields(
        _ fields: [TransformationIntentField],
        path: String,
        depth: Int
    ) throws {
        guard depth <= 4,
              fields.count <= 64,
              fields == fields.sorted(by: { $0.name < $1.name }),
              Set(fields.map(\.name)).count == fields.count else {
            throw DeclarativeRecipeError.invalidManifest("\(path) schema is unsorted, duplicated, too deep, or too large")
        }
        for field in fields {
            guard field.name.range(of: "^[A-Za-z][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil,
                  field.allowedStringValues.count <= 64,
                  field.allowedStringValues == Array(Set(field.allowedStringValues)).sorted(),
                  field.allowedStringValues.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
                throw DeclarativeRecipeError.invalidManifest("intent field '\(path).\(field.name)' is invalid")
            }
            let supportsChildren = [.object, .objectArray].contains(field.kind)
            guard supportsChildren || field.fields.isEmpty,
                  field.kind == .string || field.allowedStringValues.isEmpty else {
                throw DeclarativeRecipeError.invalidManifest("intent field '\(path).\(field.name)' has incompatible constraints")
            }
            if !field.fields.isEmpty {
                try validateFields(field.fields, path: "\(path).\(field.name)", depth: depth + 1)
            }
        }
    }

    fileprivate static func tokens(in template: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: #"\{\{([A-Z][A-Z0-9_]{0,63})\}\}"#) else {
            return []
        }
        let range = NSRange(template.startIndex..<template.endIndex, in: template)
        return Set(regex.matches(in: template, range: range).compactMap { match in
            guard let tokenRange = Swift.Range<String.Index>(match.range(at: 1), in: template) else { return nil }
            return String(template[tokenRange])
        })
    }
}

public struct DeclarativeRecipe: TransformationRecipe, Sendable {
    public let manifest: DeclarativeRecipeManifest
    public var descriptor: TransformationDescriptor { manifest.descriptor }

    public init(manifest: DeclarativeRecipeManifest) throws {
        try manifest.validate()
        self.manifest = manifest
    }

    public func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let sources = Dictionary(uniqueKeysWithValues: snapshot.sources.map { ($0.path, $0.sha256) })
        var operations: [TransformationDraftOperation] = []
        var blockers: [String] = []
        var gaps: [TransformationGap] = []
        for template in manifest.operations {
            let rendered = try render(template, intent: intent)
            let existing = sources[rendered.path]
            switch template.kind {
            case .create:
                if let existing {
                    if existing != SHA256Digest.hexDigest(rendered.content ?? "") {
                        appendCollision(path: rendered.path, summary: "Create target already exists with different content.", blockers: &blockers, gaps: &gaps)
                    }
                } else {
                    operations.append(.init(kind: .create, path: rendered.path, newContent: rendered.content, affectedSymbols: template.affectedSymbols))
                }
            case .replace:
                guard let existing else {
                    appendCollision(path: rendered.path, summary: "Replace target does not exist.", blockers: &blockers, gaps: &gaps)
                    continue
                }
                if existing != SHA256Digest.hexDigest(rendered.content ?? "") {
                    operations.append(.init(kind: .replace, path: rendered.path, expectedSHA256: existing, newContent: rendered.content, affectedSymbols: template.affectedSymbols))
                }
            case .delete:
                if let existing {
                    operations.append(.init(kind: .delete, path: rendered.path, expectedSHA256: existing, affectedSymbols: template.affectedSymbols))
                }
            }
        }
        return TransformationDraft(
            assessment: blockers.isEmpty ? descriptor.defaultAssessment : .blocked,
            ownership: intent.ownership ?? descriptor.supportedOwnershipModes.sorted { $0.rawValue < $1.rawValue }.first ?? .inPlace,
            operations: operations,
            blockers: blockers,
            gaps: gaps,
            introducedTypes: manifest.introducedTypes,
            introducedProtocols: manifest.introducedProtocols
        )
    }

    public func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        var checks: [TransformationCheck] = []
        var failed = false
        for template in manifest.operations {
            let rendered = try render(template, intent: intent)
            let url = projectRoot.appendingPathComponent(rendered.path)
            let matches: Bool
            if template.kind == .delete {
                matches = !FileManager.default.fileExists(atPath: url.path)
            } else if let expected = rendered.content,
                      let actual = try? String(contentsOf: url, encoding: .utf8) {
                matches = actual == expected
            } else {
                matches = false
            }
            failed = failed || !matches
            checks.append(TransformationCheck(
                name: "external-declarative-output:\(rendered.path)",
                status: matches ? .passed : .failed,
                detail: matches ? "Output matches the admitted template." : "Output differs from the admitted template."
            ))
        }
        checks.append(TransformationCheck(
            name: "external-declarative-output",
            status: failed ? .failed : .passed,
            detail: failed
                ? "At least one admitted output differs from its exact rendered template."
                : "Every admitted output matches its exact rendered template."
        ))
        return TransformationRecipeVerification(checks: checks.sorted { $0.name < $1.name }, failed: failed)
    }

    private func render(
        _ operation: DeclarativeRecipeOperationTemplate,
        intent: TransformationIntent
    ) throws -> (path: String, content: String?) {
        var path = operation.pathTemplate
        var content = operation.contentTemplate
        for binding in operation.bindings {
            guard let raw = intent.string(binding.intentPath) else {
                throw DeclarativeRecipeError.missingIntentValue(binding.intentPath)
            }
            let value = try encoded(raw, binding: binding)
            let token = "{{\(binding.token)}}"
            path = path.replacingOccurrences(of: token, with: value)
            content = content?.replacingOccurrences(of: token, with: value)
        }
        guard Self.noTokens(path), content.map(Self.noTokens) ?? true else {
            throw DeclarativeRecipeError.invalidTemplate("an unresolved token remains")
        }
        try TransformationPathValidator.validate(path)
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.utf8.count <= 1_024,
              !components.isEmpty,
              components.allSatisfy({
                  !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255
              }),
              !path.contains("\\"),
              path.unicodeScalars.allSatisfy({ $0.value >= 32 }),
              path.hasSuffix(".swift"),
              !path.hasPrefix(".swiftassist/"),
              !path.hasPrefix(".strictswift/") else {
            throw DeclarativeRecipeError.invalidTemplate(
                "external recipes may write only non-governance Swift source"
            )
        }
        return (path, content)
    }

    private func encoded(_ raw: String, binding: DeclarativeRecipeBinding) throws -> String {
        guard !raw.isEmpty, raw.utf8.count <= 4_096,
              raw.unicodeScalars.allSatisfy({ $0.value == 10 || $0.value >= 32 }) else {
            throw DeclarativeRecipeError.invalidTemplate("\(binding.intentPath) exceeds its safe interpolation bounds")
        }
        switch binding.encoding {
        case .swiftIdentifier:
            guard let first = raw.first, first == "_" || first.isLetter,
                  raw.dropFirst().allSatisfy({ $0 == "_" || $0.isLetter || $0.isNumber }) else {
                throw DeclarativeRecipeError.invalidTemplate("\(binding.intentPath) is not a Swift identifier")
            }
            return raw
        case .swiftStringLiteral:
            let data = try JSONEncoder().encode(raw)
            return String(decoding: data, as: UTF8.self)
        case .pathComponent:
            guard raw.utf8.count <= 128, raw != ".", raw != "..", !raw.contains("/"),
                  !raw.contains("\\"), raw.unicodeScalars.allSatisfy({ $0.value >= 32 }) else {
                throw DeclarativeRecipeError.invalidTemplate("\(binding.intentPath) is not a safe path component")
            }
            return raw
        case .allowedValue:
            guard let field = descriptor.intentSchema.field(at: binding.intentPath),
                  field.allowedStringValues.contains(raw) else {
                throw DeclarativeRecipeError.invalidTemplate("\(binding.intentPath) is outside its admitted values")
            }
            return raw
        }
    }

    private static func noTokens(_ value: String) -> Bool {
        DeclarativeRecipeManifest.tokens(in: value).isEmpty && !value.contains("{{")
    }

    private func appendCollision(
        path: String,
        summary: String,
        blockers: inout [String],
        gaps: inout [TransformationGap]
    ) {
        let detail = "\(path): \(summary)"
        blockers.append(detail)
        gaps.append(TransformationGap(
            id: "gap-\(SHA256Digest.hexDigest("\(descriptor.versionedID)|\(detail)").prefix(24))",
            category: .unsupportedSourceShape,
            source: .recipe,
            summary: detail,
            potentiallyRecipeAddressable: false,
            relatedPaths: [path],
            recommendedAction: .reviewRecipe
        ))
    }
}

public extension TransformationIntentSchemaDescriptor {
    func field(at path: String) -> TransformationIntentField? {
        let components = path.split(separator: ".").map(String.init)
        guard let first = components.first,
              var field = fields.first(where: { $0.name == first }) else { return nil }
        for component in components.dropFirst() {
            guard let next = field.fields.first(where: { $0.name == component }) else { return nil }
            field = next
        }
        return field
    }
}
