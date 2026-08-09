import Foundation
@testable import SwiftAssistCore
import XCTest

extension V2ContractTests {
    func testLiteralTimeoutRuleDoesNotMistakeShadowedSleepFunction() async throws {
        let sourceFile = try makeSourceFile(
            name: "TimeoutTests.swift",
            source: """
            func sleep(_ seconds: Double) {}
            sleep(999)
            Thread.sleep(forTimeInterval: 10)
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(configuration: configuration, projectRoot: sourceFile.url.deletingLastPathComponent())
        let findings = await AsyncTestTimeoutRule().analyze(sourceFile, in: context)

        XCTAssertEqual(findings.count, 1)
        guard let finding = findings.first else {
            return XCTFail("Expected the qualified Thread.sleep call to be reported")
        }
        XCTAssertTrue(finding.message.contains("10.0s"))
    }

    func testProhibitedCryptoRuleDoesNotFallBackToShadowedName() async throws {
        let sourceFile = try makeSourceFile(
            name: "Crypto.swift",
            source: "func MD5() {}\nMD5()\n"
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "insecure-crypto",
            parameters: [
                "prohibitedCryptoAPIs": .stringArrayValue(["CryptoKit.MD5"])
            ]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["insecure-crypto": settings])
        )
        let projectRoot = sourceFile.url.deletingLastPathComponent()
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        context.addSourceFile(sourceFile)
        let resolver = SemanticTypeResolver(mode: .off, sourceKitClient: nil, projectRoot: projectRoot)
        context.setSemanticResolver(
            resolver,
            config: SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: .hybrid,
                isStrict: true,
                modeSource: .projectYAML,
                degradation: nil,
                checkedSources: []
            )
        )
        let engine = try RuleEngine(rules: [InsecureCryptoRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertTrue(findings.isEmpty)
        XCTAssertTrue(context.skippedRules.isEmpty)
    }

    func testProhibitedCryptoRequiresAnExactAuthoritativeDeclaration() async throws {
        let findings = try await analyzeProhibitedMD5(
            resolvedName: "CryptoKit.Insecure.MD5.Type",
            declarationUSR: "s:9CryptoKit8InsecureO3MD5V",
            declarationText: "struct MD5"
        )
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.evidence, .deterministic)
        XCTAssertEqual(finding.provenance, .semantic)
        XCTAssertTrue(finding.gateable)
        XCTAssertEqual(finding.supportingContext["declarationUSR"], "s:9CryptoKit8InsecureO3MD5V")
        XCTAssertEqual(finding.location.line, 1)
        XCTAssertEqual(finding.location.column, 1)
    }

    func testProhibitedCryptoAbstainsForSameNamedDeclarationInAnotherScope() async throws {
        let findings = try await analyzeProhibitedMD5(
            resolvedName: "CryptoKit.Other.MD5.Type",
            declarationUSR: "s:9CryptoKit5OtherO3MD5V"
        )
        XCTAssertTrue(findings.isEmpty)
    }

    func testStandardAPISpellingRulesIgnoreUserDefinedMethods() async throws {
        let sourceFile = try makeSourceFile(
            name: "Output.swift",
            source: """
            struct Logger {
                func print(_ message: String) {}
                func fatalError() {}
            }
            let logger = Logger()
            logger.print("local")
            logger.fatalError()
            Swift.print("console")
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(configuration: configuration, projectRoot: sourceFile.url.deletingLastPathComponent())
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [PrintInProductionRule(), FatalErrorRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.map(\.ruleId), ["print-in-production"])
        XCTAssertEqual(findings.first?.matchedConstruct, "Swift.print(\"console\")")
    }

    func testProductionOutputPolicyExcludesOnlyExactDebugClauses() async throws {
        let sourceFile = try makeSourceFile(
            name: "Output.swift",
            source: """
            #if DEBUG
            Swift.print("debug only")
            #else
            Swift.print("production")
            #endif
            #if DEBUG || INTERNAL
            Swift.print("not proven debug-only")
            #endif
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [PrintInProductionRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.count, 2)
        XCTAssertEqual(
            findings.compactMap(\.matchedConstruct),
            ["Swift.print(\"production\")", "Swift.print(\"not proven debug-only\")"]
        )
    }

    func testExactSyntaxPoliciesDoNotDuplicateOrHonorImplicitMagicComments() async throws {
        let sourceFile = try makeSourceFile(
            name: "Policy.swift",
            source: """
            let optional: String? = "value"
            let count = optional!.count
            let value: Any = "value"
            // guaranteed known type
            let cast = value as! String
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ForceUnwrapRule(), ForceCastRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.filter { $0.ruleId == "force-unwrap" }.count, 1)
        XCTAssertEqual(findings.filter { $0.ruleId == "force-cast" }.count, 1)
    }

    func testExplicitSyntaxFindingsCarryTheExactMultilineConstruct() async throws {
        let sourceFile = try makeSourceFile(
            name: "MultilinePolicy.swift",
            source: """
            let value = makeOptional(
                argument: 1
            )!
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ForceUnwrapRule(), UnsafeDocumentationRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        let expected = """
            makeOptional(
                argument: 1
            )!
            """
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.matchedConstruct, expected)
        XCTAssertEqual(findings.first?.context["documentationStatus"], "missing")
    }

    func testConfiguredProjectPoliciesUseExactMappingsAndEdges() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-project-policy-\(UUID().uuidString)", isDirectory: true)
        let moduleA = root.appendingPathComponent("Modules/A/A.swift")
        let moduleB = root.appendingPathComponent("Modules/B/B.swift")
        let uiFile = root.appendingPathComponent("Sources/UI/View.swift")
        try FileManager.default.createDirectory(
            at: moduleA.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: moduleB.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: uiFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "import B\nstruct AType {}\n".write(to: moduleA, atomically: true, encoding: .utf8)
        try "import A\nstruct BType {}\n".write(to: moduleB, atomically: true, encoding: .utf8)
        try "import DataKit\nstruct DatabaseView {}\n".write(
            to: uiFile,
            atomically: true,
            encoding: .utf8
        )
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let circularSettings = RuleSpecificConfiguration(
            ruleId: "circular-dependency",
            parameters: [
                "sourceModuleMappings": .stringArrayValue([
                    "Modules/A/**=A", "Modules/B/**=B"
                ])
            ]
        )
        let layerSettings = RuleSpecificConfiguration(
            ruleId: "layered-dependencies",
            parameters: [
                "sourceLayerMappings": .stringArrayValue(["Sources/UI/**=ui"]),
                "moduleLayerMappings": .stringArrayValue(["DataKit=data"]),
                "forbiddenLayerDependencies": .stringArrayValue(["ui->data"])
            ]
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "circular-dependency": circularSettings,
                    "layered-dependencies": layerSettings
                ]
            )
        )
        let files = try [moduleA, moduleB, uiFile].map { try SourceFile(url: $0) }
        let context = AnalysisContext(configuration: configuration, projectRoot: root)
        files.forEach(context.addSourceFile)
        let engine = try RuleEngine(
            rules: [CircularDependencyGraphRule(), EnhancedLayeredDependenciesRule()]
        )

        let findings = await engine.analyze(files, in: context, configuration: configuration)
        XCTAssertEqual(findings.filter { $0.ruleId == "circular-dependency" }.count, 1)
        XCTAssertEqual(findings.filter { $0.ruleId == "layered-dependencies" }.count, 1)
        XCTAssertTrue(findings.allSatisfy { $0.gateable && $0.provenance == .projectGraph })
        XCTAssertTrue(findings.contains { $0.matchedConstruct == "import DataKit" })
    }

    func testImportPolicyTreatsSelectiveImportAsItsOwningModule() async throws {
        let sourceFile = try makeSourceFile(
            name: "SelectiveImport.swift",
            source: """
            import struct Foundation.Date
            import FoundationExtras
            """
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "import-direction",
            enabled: true,
            severity: .error,
            parameters: ["forbiddenImports": .stringArrayValue(["Foundation"])]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["import-direction": settings])
        )
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ImportDirectionRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.location.line, 1)
        XCTAssertEqual(findings.first?.matchedConstruct, "import struct Foundation.Date")
        XCTAssertEqual(findings.first?.supportingContext["module"], "Foundation")
    }

    func testRuleFilePatternsControlApplicableSources() async throws {
        let excluded = try makeSourceFile(
            name: "StrictSwiftCLICommand.swift",
            source: "let value: Int? = 1\n_ = value!\n"
        )
        let included = try makeSourceFile(
            name: "StrictSwiftCoreValue.swift",
            source: "let value: Int? = 1\n_ = value!\n"
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "force-unwrap",
            filePatterns: FilePatternConfiguration(exclude: ["StrictSwiftCLICommand.swift"])
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: ["force-unwrap": settings])
        )
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: included.url.deletingLastPathComponent()
        )
        context.addSourceFile(excluded)
        context.addSourceFile(included)
        let engine = try RuleEngine(rules: [ForceUnwrapRule()])

        XCTAssertFalse(
            configuration.shouldAnalyze(ruleId: "force-unwrap", file: excluded.url.path)
        )
        XCTAssertTrue(
            configuration.shouldAnalyze(ruleId: "force-unwrap", file: included.url.path)
        )

        let findings = await engine.analyze(
            [excluded, included],
            in: context,
            configuration: configuration
        )
        XCTAssertEqual(findings.map(\.location.file), [included.url])
    }

    func testRuleFilePatternsDecodePartialOverridesWithDefaults() throws {
        let configuration = try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            print-in-production:
              filePatterns:
                exclude:
                  - Sources/StrictSwiftCLI/
        """)

        let patterns = try XCTUnwrap(
            configuration.advanced.ruleSettings["print-in-production"]?.filePatterns
        )
        XCTAssertEqual(patterns.include, [])
        XCTAssertEqual(patterns.exclude, ["Sources/StrictSwiftCLI/"])
        XCTAssertFalse(patterns.excludeTestFiles)
        XCTAssertTrue(patterns.excludeGeneratedFiles)
    }
}
