import Foundation
import SwiftSyntax

private struct TestDoubleFunction {
    struct Parameter {
        let localName: String
        let type: String
    }

    let name: String
    let signature: String
    let parameters: [Parameter]
    let returnType: String
    let isThrowing: Bool
}

private final class ProtocolRequirementLocator: SyntaxVisitor {
    let requestedName: String
    var protocolCount = 0
    var functions: [TestDoubleFunction] = []
    var unsupported: [String] = []

    init(requestedName: String) {
        self.requestedName = requestedName
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.name.text == requestedName else { return .skipChildren }
        protocolCount += 1
        if !node.attributes.isEmpty {
            unsupported.append("attributed protocol \(node.name.text)")
        }
        if !node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.public) }) {
            unsupported.append("non-public protocol \(node.name.text)")
        }
        if node.primaryAssociatedTypeClause != nil || node.genericWhereClause != nil {
            unsupported.append("generic protocol shape \(node.name.text)")
        }
        for inherited in node.inheritanceClause?.inheritedTypes ?? [] {
            let spelling = inherited.type.trimmedDescription
            let leaf = spelling.split(separator: ".").last.map(String.init) ?? spelling
            if leaf != "Sendable" && leaf != "AnyObject" {
                unsupported.append("inherited protocol \(spelling)")
            }
        }
        for member in node.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                collect(function)
            } else {
                unsupported.append(member.decl.trimmedDescription)
            }
        }
        return .skipChildren
    }

    private func collect(_ node: FunctionDeclSyntax) {
        guard node.attributes.isEmpty, node.modifiers.isEmpty else {
            unsupported.append("attributed or modified requirement \(node.name.text)")
            return
        }
        guard case .identifier(_) = node.name.tokenKind,
              node.name.text != "invocationCount" else {
            unsupported.append("unsupported function name \(node.name.trimmedDescription)")
            return
        }
        guard node.genericParameterClause == nil, node.genericWhereClause == nil else {
            unsupported.append("generic requirement \(node.name.text)")
            return
        }
        guard node.signature.effectSpecifiers?.asyncSpecifier?.tokenKind == .keyword(.async) else {
            unsupported.append("synchronous requirement \(node.name.text)")
            return
        }
        let throwsSpelling = node.signature.effectSpecifiers?.throwsClause?.trimmedDescription
        guard throwsSpelling == nil || throwsSpelling == "throws" else {
            unsupported.append("unsupported throwing effect in \(node.name.text)")
            return
        }
        guard !usesUnsupportedType(node.signature.returnClause?.type) else {
            unsupported.append("Self or opaque return type in \(node.name.text)")
            return
        }
        var parameters: [TestDoubleFunction.Parameter] = []
        for (index, parameter) in node.signature.parameterClause.parameters.enumerated() {
            guard parameter.attributes.isEmpty,
                  parameter.modifiers.isEmpty,
                  parameter.ellipsis == nil,
                  parameter.defaultValue == nil,
                  !parameter.type.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "inout" }),
                  !usesUnsupportedType(parameter.type) else {
                unsupported.append("unsupported parameter shape in \(node.name.text)")
                return
            }
            let localName: String
            if let second = parameter.secondName {
                guard second.text != "_" else {
                    unsupported.append("discarded local parameter in \(node.name.text)")
                    return
                }
                localName = second.trimmedDescription
            } else if parameter.firstName.text == "_" {
                localName = "argument\(index + 1)"
            } else {
                localName = parameter.firstName.trimmedDescription
            }
            parameters.append(
                TestDoubleFunction.Parameter(
                    localName: localName,
                    type: parameter.type.trimmedDescription
                )
            )
        }
        let returnType = node.signature.returnClause?.type.trimmedDescription ?? "Void"
        let throwing = node.signature.effectSpecifiers?.throwsClause != nil
        functions.append(
            TestDoubleFunction(
                name: node.name.text,
                signature: node.signature.trimmedDescription,
                parameters: parameters,
                returnType: returnType,
                isThrowing: throwing
            )
        )
    }

    private func usesUnsupportedType(_ type: TypeSyntax?) -> Bool {
        guard let type else { return false }
        return type.tokens(viewMode: .sourceAccurate).contains {
            $0.text == "Self" || $0.text == "some"
        }
    }
}

private struct TestDoubleRequest {
    let protocolName: String
    let typeName: String
    let output: String
    let imports: [String]
    let intentID: String

    init(intent: TransformationIntent) throws {
        guard let protocolName = intent.string("target.symbol"),
              let typeName = intent.string("testDouble.name"),
              let output = intent.string("output") else {
            throw TransformationError.invalidIntent(
                "target.symbol, testDouble.name and output are required"
            )
        }
        try SyntaxRecipeSupport.validateIdentifier(typeName, field: "testDouble.name")
        let imports = intent.strings("imports") ?? []
        for module in imports {
            try SyntaxRecipeSupport.validateIdentifier(module, field: "imports")
        }
        try TransformationPathValidator.validate(output)
        self.protocolName = protocolName
        self.typeName = typeName
        self.output = output
        self.imports = imports
        intentID = intent.id
    }
}

struct DeriveTestDoubleRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "derive-test-double",
        version: 1,
        title: "Derive an async protocol test double",
        summary: "Generates an actor-isolated, invocation-counting test double for a bounded async protocol surface.",
        transformationClass: .constrainedSynthesis,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.managed],
        defaultAssessment: .review,
        supportedSourceRoles: [.test],
        contextApplicability: TransformationContextApplicability(subjectKinds: [.protocol]),
        managedOutputRoots: ["Tests"],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("target", required: true, fields: [
                .string("symbol", required: true),
            ]),
            .object("testDouble", required: true, fields: [
                .string("name", required: true),
            ]),
            .strings("imports"),
            .string("output", required: true),
            .string("ownership", required: true, allowed: ["managed"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .managedGeneration,
            recipeVerifier: "exact-managed-test-double",
            requiresBuild: true,
            requiresTests: true,
            requiresManagedDriftCheck: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-repository-test-double
        recipe: derive-test-double@1
        target:
          symbol: TaskRepository
        testDouble:
          name: TaskRepositoryTestDouble
        output: Tests/DomainTests/Generated/TaskRepositoryTestDouble.swift
        ownership: managed
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let request = try TestDoubleRequest(intent: intent)
        guard request.output.hasPrefix("Tests/") || request.output.contains("/Tests/") else {
            return blocked("Managed test doubles must be written beneath a test source root.")
        }
        guard !policy.isProtected(request.output) else {
            return blocked("Output '\(request.output)' is protected by transformation policy.")
        }
        let locator = try requirements(for: request.protocolName, snapshot: snapshot)
        guard locator.unsupported.isEmpty else {
            return blocked(
                "derive-test-double@1 supports public, direct async function requirements only: " +
                    locator.unsupported.sorted().joined(separator: "; ")
            )
        }
        guard !locator.functions.isEmpty else {
            return blocked("Protocol '\(request.protocolName)' has no supported async function requirements.")
        }
        let functionNames = locator.functions.map(\.name)
        guard Set(functionNames).count == functionNames.count else {
            return blocked(
                "derive-test-double@1 requires unique function names because handler storage and invocation counts are name-keyed."
            )
        }
        let content = render(request: request, functions: locator.functions)
        try SyntaxRecipeSupport.validateGeneratedSwiftSource(content, context: "test-double source")
        let destination = try AtomicWorkspaceTransaction.containedURL(
            request.output,
            root: snapshot.projectRoot,
            allowMissing: true
        )
        if FileManager.default.fileExists(atPath: destination.path) {
            let existing = try String(contentsOf: destination, encoding: .utf8)
            return existingOutputDraft(
                existing: existing,
                request: request,
                functions: locator.functions
            )
        }
        return TransformationDraft(
            assessment: .review,
            ownership: .managed,
            operations: [
                TransformationDraftOperation(
                    kind: .create,
                    path: request.output,
                    expectedSHA256: nil,
                    newContent: content,
                    affectedSymbols: [request.protocolName, request.typeName]
                )
            ],
            decisions: [],
            approvals: [
                TransformationApprovalRequirement(
                    id: "managed-test-double",
                    reason: "Review the generated test API and actor-isolated invocation semantics before admitting managed ownership."
                )
            ],
            manualExtensionPoints: [],
            warnings: [],
            blockers: [],
            introducedTypes: 1,
            introducedProtocols: 0
        )
    }

    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        let request = try TestDoubleRequest(intent: intent)
        let locator = try? requirements(for: request.protocolName, snapshot: after)
        let functions = locator.flatMap { $0.unsupported.isEmpty ? $0.functions : nil }
        let expected = functions.map { render(request: request, functions: $0) }
        let generated = after.sourceFiles.first {
            WorkspaceLoader.relativePath($0.url, from: after.projectRoot) == request.output
        }?.source()
        let passed = expected != nil && generated == expected
        return TransformationRecipeVerification(
            checks: [.init(
                name: "exact-managed-test-double",
                status: passed ? .passed : .failed,
                detail: passed
                    ? "The managed output is byte-identical to the admitted direct protocol surface."
                    : "The managed output or admitted protocol surface differs from the planned test double."
            )],
            failed: !passed
        )
    }

    private func requirements(
        for protocolName: String,
        snapshot: WorkspaceSnapshot
    ) throws -> ProtocolRequirementLocator {
        let locators = snapshot.sourceFiles.map { file -> (SourceFile, ProtocolRequirementLocator) in
            let locator = ProtocolRequirementLocator(requestedName: protocolName)
            locator.walk(file.tree)
            return (file, locator)
        }.filter { $0.1.protocolCount > 0 }
        guard !locators.isEmpty else { throw WorkspaceError.symbolNotFound(protocolName) }
        guard locators.count == 1, locators[0].1.protocolCount == 1 else {
            throw WorkspaceError.ambiguousSymbol(
                protocolName,
                candidates: locators.map { WorkspaceLoader.relativePath($0.0.url, from: snapshot.projectRoot) }
            )
        }
        return locators[0].1
    }

    private func existingOutputDraft(
        existing: String,
        request: TestDoubleRequest,
        functions: [TestDoubleFunction]
    ) -> TransformationDraft {
        let provenance = managedHeader(request: request).joined(separator: "\n") + "\n"
        guard existing.hasPrefix(provenance) else {
            return blocked("Output '\(request.output)' already exists without exact SwiftAssist ownership provenance.")
        }
        let expected = render(request: request, functions: functions)
        guard existing != expected else { return satisfied() }
        return TransformationDraft(
            assessment: .review,
            ownership: .managed,
            operations: [
                TransformationDraftOperation(
                    kind: .replace,
                    path: request.output,
                    expectedSHA256: SHA256Digest.hexDigest(existing),
                    newContent: expected,
                    affectedSymbols: [request.protocolName, request.typeName]
                )
            ],
            approvals: [
                TransformationApprovalRequirement(
                    id: "managed-test-double-regeneration",
                    reason: "Managed output drifted from the exact protocol-derived representation."
                )
            ],
            warnings: ["Managed output drift was detected and will be regenerated."]
        )
    }

    private func render(
        request: TestDoubleRequest,
        functions: [TestDoubleFunction]
    ) -> String {
        var lines = managedHeader(request: request)
        lines.append("")
        lines.append(contentsOf: request.imports.sorted().map { "import \($0)" })
        if !request.imports.isEmpty { lines.append("") }
        lines.append("public actor \(request.typeName): \(request.protocolName) {")
        lines.append("    private var invocationCounts: [String: Int] = [:]")
        lines.append("")
        for function in functions {
            let closureParameters = function.parameters.map(\.type).joined(separator: ", ")
            let throwing = function.isThrowing ? " throws" : ""
            lines.append(
                "    private let \(function.name)Handler: @Sendable (\(closureParameters)) async\(throwing) -> \(function.returnType)"
            )
        }
        lines.append("")
        let initializerParameters = functions.map { function in
            let closureParameters = function.parameters.map(\.type).joined(separator: ", ")
            let throwing = function.isThrowing ? " throws" : ""
            return "        \(function.name)Handler: @escaping @Sendable (\(closureParameters)) async\(throwing) -> \(function.returnType)"
        }
        lines.append("    public init(")
        lines.append(initializerParameters.joined(separator: ",\n"))
        lines.append("    ) {")
        for function in functions {
            lines.append("        self.\(function.name)Handler = \(function.name)Handler")
        }
        lines.append("    }")
        lines.append("")
        lines.append("    public func invocationCount(for function: String) -> Int {")
        lines.append("        invocationCounts[function, default: 0]")
        lines.append("    }")
        for function in functions {
            lines.append("")
            lines.append("    public func \(function.name)\(function.signature) {")
            lines.append("        invocationCounts[\"\(function.name)\", default: 0] += 1")
            let arguments = function.parameters.map(\.localName).joined(separator: ", ")
            let call = "\(function.isThrowing ? "try " : "")await \(function.name)Handler(\(arguments))"
            if function.returnType == "Void" || function.returnType == "()" {
                lines.append("        \(call)")
            } else {
                lines.append("        return \(call)")
            }
            lines.append("    }")
        }
        lines.append("}")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private func managedHeader(request: TestDoubleRequest) -> [String] {
        [
            "// Generated by SwiftAssist.",
            "// Recipe: \(descriptor.versionedID)",
            "// Intent: \(request.intentID)",
            "// Content identity is bound by the transformation plan.",
            "// Do not edit directly.",
        ]
    }

    private func satisfied() -> TransformationDraft {
        TransformationDraft(
            assessment: .automatic,
            ownership: .managed,
            operations: [],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: ["Managed test double is already byte-identical to the recipe output."],
            blockers: [],
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }

    private func blocked(_ reason: String) -> TransformationDraft {
        TransformationDraft(
            assessment: .blocked,
            ownership: .managed,
            operations: [],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: [],
            blockers: [reason],
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }
}
