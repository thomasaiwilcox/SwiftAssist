import Foundation
@testable import SwiftAssistCore
import XCTest

extension V2ContractTests {
    func makeSourceFile(name: String, source: String) throws -> SourceFile {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try source.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { await removeTemporaryItem(at: directory) }
        return try SourceFile(url: url)
    }

    func analyzeProhibitedMD5(
        resolvedName: String,
        declarationUSR: String,
        declarationText: String? = nil
    ) async throws -> [Violation] {
        let sourceFile = try makeSourceFile(name: "Crypto.swift", source: "MD5()\n")
        let settings = RuleSpecificConfiguration(
            ruleId: "insecure-crypto",
            enabled: true,
            severity: .error,
            parameters: [
                "prohibitedCryptoAPIs": .stringArrayValue(["CryptoKit.Insecure.MD5"])
            ]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["insecure-crypto": settings])
        )
        let projectRoot = sourceFile.url.deletingLastPathComponent()
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        context.addSourceFile(sourceFile)
        let resolver = SemanticTypeResolver(
            mode: .full,
            sourceKitClient: nil,
            projectRoot: projectRoot
        )
        let reference = SemanticTypeResolver.ReferenceLocation(
            file: sourceFile.url.path,
            line: 1,
            column: 1,
            identifier: "MD5"
        )
        await resolver.registerAuthoritativeResolutions([
            reference: SemanticTypeResolver.ResolvedType(
                fullyQualifiedName: resolvedName,
                moduleName: "CryptoKit",
                declarationUSR: declarationUSR,
                declarationName: "MD5",
                declarationText: declarationText,
                isInternal: false,
                kind: .struct,
                confidence: 1.0,
                source: .sourceKit
            )
        ])
        context.setSemanticResolver(
            resolver,
            config: SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: .full,
                isStrict: true,
                modeSource: .projectYAML,
                degradation: nil,
                checkedSources: []
            )
        )
        return try await RuleEngine(rules: [InsecureCryptoRule()])
            .analyze(sourceFile, in: context, configuration: configuration)
    }

    func loadYAML(_ yaml: String) throws -> Configuration {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(".strictswift.yml")
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try Configuration.load(from: url)
    }
}

struct RegistryRuleA: Rule {
    let id = "registry-test"
    let name = "Registry A"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

struct RegistryRuleB: Rule {
    let id = "registry-test"
    let name = "Registry B"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

struct MismatchedDescriptorRule: Rule {
    let id = "registry-mismatched-rule"
    let name = "Mismatched descriptor"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    var descriptor: RuleDescriptor {
        RuleDescriptor(
            id: "registry-other-rule",
            name: name,
            description: description,
            category: category,
            evidence: .advisory,
            provenance: .syntax,
            requiredCapabilities: [.syntax],
            defaultSeverity: defaultSeverity,
            enabledByDefault: enabledByDefault
        )
    }
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

struct DuplicateOptionDescriptorRule: Rule {
    let id = "registry-duplicate-option"
    let name = "Duplicate option descriptor"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    var descriptor: RuleDescriptor {
        RuleDescriptor(
            id: id,
            name: name,
            description: description,
            category: category,
            evidence: .advisory,
            provenance: .syntax,
            requiredCapabilities: [.syntax],
            defaultSeverity: defaultSeverity,
            enabledByDefault: enabledByDefault,
            options: [
                RuleOptionDescriptor(name: "threshold", type: .integer),
                RuleOptionDescriptor(name: "threshold", type: .integer),
            ]
        )
    }
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

struct InvalidDefaultDescriptorRule: Rule {
    let id = "registry-invalid-default"
    let name = "Invalid default descriptor"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    var descriptor: RuleDescriptor {
        RuleDescriptor(
            id: id,
            name: name,
            description: description,
            category: category,
            evidence: .advisory,
            provenance: .syntax,
            requiredCapabilities: [.syntax],
            defaultSeverity: defaultSeverity,
            enabledByDefault: enabledByDefault,
            options: [
                RuleOptionDescriptor(
                    name: "threshold",
                    type: .integer,
                    defaultValue: .stringValue("ten")
                ),
            ]
        )
    }
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

struct DuplicateAdvisoryRule: Rule {
    let id = "duplicate-advice"
    let name = "Duplicate advice"
    let description = "Deduplication fixture"
    let category = RuleCategory.architecture

    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let finding = Violation(
            ruleId: id,
            category: category,
            severity: .error,
            message: "Review this construct",
            location: Location(file: sourceFile.url, line: 1, column: 1)
        )
        return [finding, finding]
    }
}

struct CrossFileSuppressionRule: Rule {
    let id = "cross-file-suppression"
    let name = "Cross-file suppression"
    let description = "Cross-file suppression fixture"
    let category = RuleCategory.architecture
    let reportedFile: URL

    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        [
            Violation(
                ruleId: id,
                category: category,
                severity: .warning,
                message: "Review the reported file",
                location: Location(file: reportedFile, line: 2, column: 1)
            )
        ]
    }
}
