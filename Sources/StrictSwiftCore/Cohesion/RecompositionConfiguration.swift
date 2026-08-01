import Foundation

/// How StrictSwift discovers source-file families that may be recomposed.
public enum RecompositionInference: String, Codable, CaseIterable, Sendable {
    case ownerAndName = "owner-and-name"
    case explicitOnly = "explicit-only"
}

/// Treatment for comments that describe only the physical file split.
public enum LayoutCommentPolicy: String, Codable, CaseIterable, Sendable {
    case recognizedOnly = "recognized-only"
    case preserve
    case review
}

/// Project-authored policy for one source-file family.
public enum RecompositionFamilyPolicy: String, Codable, CaseIterable, Sendable {
    case approved
    case protected
    case enforce
}

/// An explicitly named source-file family.
public struct RecompositionFamilyConfiguration: Codable, Equatable, Sendable {
    public let id: String
    public let target: String
    public let owner: String?
    public let destination: String
    public let include: [String]
    public let exclude: [String]
    public let policy: RecompositionFamilyPolicy

    public init(
        id: String,
        target: String,
        owner: String? = nil,
        destination: String,
        include: [String],
        exclude: [String] = [],
        policy: RecompositionFamilyPolicy = .approved
    ) {
        self.id = id
        self.target = target
        self.owner = owner
        self.destination = destination
        self.include = include
        self.exclude = exclude
        self.policy = policy
    }
}

extension RecompositionFamilyConfiguration {
    private enum CodingKeys: String, CodingKey {
        case id, target, owner, destination, include, exclude, policy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            target: try container.decode(String.self, forKey: .target),
            owner: try container.decodeIfPresent(String.self, forKey: .owner),
            destination: try container.decode(String.self, forKey: .destination),
            include: try container.decode([String].self, forKey: .include),
            exclude: try container.decodeIfPresent([String].self, forKey: .exclude) ?? [],
            policy: try container.decodeIfPresent(
                RecompositionFamilyPolicy.self,
                forKey: .policy
            ) ?? .approved
        )
    }
}

/// A verification process invocation. It is deliberately argv-based: StrictSwift
/// never passes this configuration through a shell.
public struct RecompositionVerificationCommand: Codable, Equatable, Sendable {
    public let name: String
    public let executable: String
    public let arguments: [String]
    public let workingDirectory: String?
    public let environment: [String: String]
    public let timeoutSeconds: Int

    public init(
        name: String,
        executable: String,
        arguments: [String] = [],
        workingDirectory: String? = nil,
        environment: [String: String] = [:],
        timeoutSeconds: Int = 1_800
    ) {
        self.name = name
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.timeoutSeconds = timeoutSeconds
    }
}

extension RecompositionVerificationCommand {
    private enum CodingKeys: String, CodingKey {
        case name, executable, arguments, workingDirectory, environment, timeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            executable: try container.decode(String.self, forKey: .executable),
            arguments: try container.decodeIfPresent([String].self, forKey: .arguments) ?? [],
            workingDirectory: try container.decodeIfPresent(
                String.self,
                forKey: .workingDirectory
            ),
            environment: try container.decodeIfPresent(
                [String: String].self,
                forKey: .environment
            ) ?? [:],
            timeoutSeconds: try container.decodeIfPresent(
                Int.self,
                forKey: .timeoutSeconds
            ) ?? 1_800
        )
    }
}

/// Verification policy for a recomposition campaign.
public struct RecompositionVerificationConfiguration: Codable, Equatable, Sendable {
    public let requireBuild: Bool
    public let requireTests: Bool
    public let requireAPIStability: Bool
    public let requireStrictSwift: Bool
    public let allowMissingTests: Bool
    public let commands: [RecompositionVerificationCommand]

    public init(
        requireBuild: Bool = true,
        requireTests: Bool = true,
        requireAPIStability: Bool = true,
        requireStrictSwift: Bool = true,
        allowMissingTests: Bool = false,
        commands: [RecompositionVerificationCommand] = []
    ) {
        self.requireBuild = requireBuild
        self.requireTests = requireTests
        self.requireAPIStability = requireAPIStability
        self.requireStrictSwift = requireStrictSwift
        self.allowMissingTests = allowMissingTests
        self.commands = commands
    }
}

extension RecompositionVerificationConfiguration {
    private enum CodingKeys: String, CodingKey {
        case requireBuild, requireTests, requireAPIStability, requireStrictSwift
        case allowMissingTests, commands
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            requireBuild: try container.decodeIfPresent(
                Bool.self,
                forKey: .requireBuild
            ) ?? true,
            requireTests: try container.decodeIfPresent(
                Bool.self,
                forKey: .requireTests
            ) ?? true,
            requireAPIStability: try container.decodeIfPresent(
                Bool.self,
                forKey: .requireAPIStability
            ) ?? true,
            requireStrictSwift: try container.decodeIfPresent(
                Bool.self,
                forKey: .requireStrictSwift
            ) ?? true,
            allowMissingTests: try container.decodeIfPresent(
                Bool.self,
                forKey: .allowMissingTests
            ) ?? false,
            commands: try container.decodeIfPresent(
                [RecompositionVerificationCommand].self,
                forKey: .commands
            ) ?? []
        )
    }
}

/// Typed schema-v2 configuration for deterministic file recomposition.
public struct RecompositionConfiguration: Codable, Equatable, Sendable {
    public let inference: RecompositionInference
    public let minimumFragments: Int
    /// Nil inherits `advanced.thresholds.maxFileLength`.
    public let maximumOutputLines: Int?
    public let rewriteLayoutComments: LayoutCommentPolicy
    public let protectedPaths: [String]
    public let protectedSymbols: [String]
    public let families: [RecompositionFamilyConfiguration]
    public let verification: RecompositionVerificationConfiguration

    public init(
        inference: RecompositionInference = .ownerAndName,
        minimumFragments: Int = 3,
        maximumOutputLines: Int? = nil,
        rewriteLayoutComments: LayoutCommentPolicy = .recognizedOnly,
        protectedPaths: [String] = [],
        protectedSymbols: [String] = [],
        families: [RecompositionFamilyConfiguration] = [],
        verification: RecompositionVerificationConfiguration = .init()
    ) {
        self.inference = inference
        self.minimumFragments = minimumFragments
        self.maximumOutputLines = maximumOutputLines
        self.rewriteLayoutComments = rewriteLayoutComments
        self.protectedPaths = protectedPaths
        self.protectedSymbols = protectedSymbols
        self.families = families
        self.verification = verification
    }

    public func maximumLines(in configuration: Configuration) -> Int {
        maximumOutputLines ?? configuration.advanced.thresholds.maxFileLength
    }

    func validate() throws {
        guard minimumFragments >= 2 else {
            throw ConfigurationError.invalidRuleConfiguration(
                "recomposition.minimumFragments must be at least 2"
            )
        }
        if let maximumOutputLines, maximumOutputLines <= 0 {
            throw ConfigurationError.invalidRuleConfiguration(
                "recomposition.maximumOutputLines must be greater than zero"
            )
        }

        var familyIdentifiers = Set<String>()
        for family in families {
            guard Self.isIdentifier(family.id) else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "recomposition family id '\(family.id)' must use lowercase kebab-case"
                )
            }
            guard familyIdentifiers.insert(family.id).inserted else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "recomposition family id '\(family.id)' is duplicated"
                )
            }
            guard !family.target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !family.destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !family.include.isEmpty else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "recomposition family '\(family.id)' requires target, destination, and include"
                )
            }
        }

        var commandNames = Set<String>()
        for command in verification.commands {
            guard !command.name.isEmpty, commandNames.insert(command.name).inserted else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "recomposition verification command names must be non-empty and unique"
                )
            }
            guard !command.executable.isEmpty, command.timeoutSeconds > 0 else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "recomposition verification command '\(command.name)' requires an executable and positive timeout"
                )
            }
        }
    }

    private static func isIdentifier(_ value: String) -> Bool {
        guard let first = value.first, first.isLowercase,
              let last = value.last, last.isLetter || last.isNumber else {
            return false
        }
        return value.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" } &&
            !value.contains("--")
    }
}

extension RecompositionConfiguration {
    private enum CodingKeys: String, CodingKey {
        case inference, minimumFragments, maximumOutputLines, rewriteLayoutComments
        case protectedPaths, protectedSymbols, families, verification
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            inference: try container.decodeIfPresent(
                RecompositionInference.self,
                forKey: .inference
            ) ?? .ownerAndName,
            minimumFragments: try container.decodeIfPresent(
                Int.self,
                forKey: .minimumFragments
            ) ?? 3,
            maximumOutputLines: try container.decodeIfPresent(
                Int.self,
                forKey: .maximumOutputLines
            ),
            rewriteLayoutComments: try container.decodeIfPresent(
                LayoutCommentPolicy.self,
                forKey: .rewriteLayoutComments
            ) ?? .recognizedOnly,
            protectedPaths: try container.decodeIfPresent(
                [String].self,
                forKey: .protectedPaths
            ) ?? [],
            protectedSymbols: try container.decodeIfPresent(
                [String].self,
                forKey: .protectedSymbols
            ) ?? [],
            families: try container.decodeIfPresent(
                [RecompositionFamilyConfiguration].self,
                forKey: .families
            ) ?? [],
            verification: try container.decodeIfPresent(
                RecompositionVerificationConfiguration.self,
                forKey: .verification
            ) ?? .init()
        )
    }
}
