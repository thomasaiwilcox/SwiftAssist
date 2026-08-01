import Foundation

/// Selects which deployment roles participate in an analysis run.
public enum AnalysisScope: String, Codable, CaseIterable, Sendable {
    case production
    case tests
    case all

    public func includes(_ role: SourceRole) -> Bool {
        switch (self, role) {
        case (.production, .production), (.tests, .test), (.all, _):
            return true
        default:
            return false
        }
    }
}

/// Whether a source is part of a shipping target or a test-only target.
public enum SourceRole: String, Codable, CaseIterable, Hashable, Sendable {
    case production
    case test
}

/// The default rule policy applied when test sources are explicitly selected.
public enum TestAnalysisPolicy: String, Codable, CaseIterable, Sendable {
    case relaxed
    case strict
    case testRulesOnly = "test-rules-only"
}

/// How StrictSwift determined a source's role.
public enum SourceClassificationSource: String, Codable, Sendable {
    case authoritativeTarget = "authoritative-target"
    case swiftPackage = "swift-package"
    case configuredMapping = "configured-mapping"
    case conventionalRoot = "conventional-root"
    case conventionalName = "conventional-name"
    case assumedProduction = "assumed-production"
}

/// An explicit mapping for projects that do not use Sources/ and Tests/.
public struct SourceRoleMapping: Codable, Equatable, Sendable {
    public let role: SourceRole
    public let paths: [String]

    public init(role: SourceRole, paths: [String]) {
        self.role = role
        self.paths = paths
    }
}

/// Stable metadata carried from discovery through reporting.
public struct SourceClassification: Codable, Equatable, Sendable {
    public let role: SourceRole
    public let targetName: String?
    public let source: SourceClassificationSource

    public init(
        role: SourceRole,
        targetName: String? = nil,
        source: SourceClassificationSource
    ) {
        self.role = role
        self.targetName = targetName
        self.source = source
    }

    public static let productionDefault = SourceClassification(
        role: .production,
        source: .assumedProduction
    )
}

public enum SourceRoleClassificationError: Error, LocalizedError, Equatable {
    case conflictingMappings(path: String, roles: [SourceRole])

    public var errorDescription: String? {
        switch self {
        case .conflictingMappings(let path, let roles):
            return "Source '\(path)' matches conflicting role mappings: " +
                roles.map(\.rawValue).sorted().joined(separator: ", ")
        }
    }
}

/// Build-free source role classification shared by every analysis entry point.
public struct SourceRoleClassifier: Sendable {
    private let projectRoot: URL
    private let mappings: [SourceRoleMapping]
    private let authoritativeRole: SourceRole?
    private let targetName: String?

    public init(
        projectRoot: URL,
        mappings: [SourceRoleMapping] = [],
        authoritativeRole: SourceRole? = nil,
        targetName: String? = nil
    ) {
        self.projectRoot = projectRoot.standardizedFileURL
        self.mappings = mappings
        self.authoritativeRole = authoritativeRole
        self.targetName = targetName
    }

    public func classify(_ url: URL) throws -> SourceClassification {
        if let authoritativeRole {
            return SourceClassification(
                role: authoritativeRole,
                targetName: targetName,
                source: .authoritativeTarget
            )
        }

        let standardizedURL = url.standardizedFileURL
        let relativePath = Self.relativePath(of: standardizedURL, from: projectRoot)
        let mappedRoles = Set(mappings.compactMap { mapping -> SourceRole? in
            mapping.paths.contains {
                ConfiguredDependencyPolicy.matches(pattern: $0, candidate: relativePath)
            } ? mapping.role : nil
        })
        if mappedRoles.count > 1 {
            throw SourceRoleClassificationError.conflictingMappings(
                path: relativePath,
                roles: Array(mappedRoles)
            )
        }
        if let role = mappedRoles.first {
            return SourceClassification(
                role: role,
                targetName: targetName,
                source: .configuredMapping
            )
        }

        let relativeComponents = relativePath.split(separator: "/").map(String.init)
        if let firstConventionalRoot = relativeComponents.first(where: {
            $0 == "Sources" || $0 == "Tests"
        }) {
            return SourceClassification(
                role: firstConventionalRoot == "Tests" ? .test : .production,
                targetName: targetName,
                source: .conventionalRoot
            )
        }

        let stem = standardizedURL.deletingPathExtension().lastPathComponent
        let parentNames = relativeComponents.dropLast()
        if Self.isExactTestName(stem) || parentNames.contains(where: Self.isExactTestName) {
            return SourceClassification(
                role: .test,
                targetName: targetName,
                source: .conventionalName
            )
        }

        return SourceClassification(
            role: .production,
            targetName: targetName,
            source: .assumedProduction
        )
    }

    private static func relativePath(of url: URL, from root: URL) -> String {
        let path = url.path
        if path == root.path {
            return ""
        }
        if path.hasPrefix(root.path + "/") {
            return String(path.dropFirst(root.path.count + 1))
        }
        return path
    }

    private static func isExactTestName(_ value: String) -> Bool {
        let lowercased = value.lowercased()
        if ["test", "tests", "spec", "specs"].contains(lowercased) {
            return true
        }
        return value.hasSuffix("Test") || value.hasSuffix("Tests") ||
            value.hasSuffix("Spec") || value.hasSuffix("Specs")
    }
}
