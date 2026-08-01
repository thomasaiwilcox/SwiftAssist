import Foundation
import SwiftSyntax

private struct TestDoubleFunction {
    struct Parameter {
        let declaration: String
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
        for member in node.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                collect(function)
            } else if member.decl.is(VariableDeclSyntax.self) ||
                        member.decl.is(SubscriptDeclSyntax.self) ||
                        member.decl.is(AssociatedTypeDeclSyntax.self) {
                unsupported.append(member.decl.trimmedDescription)
            }
        }
        return .skipChildren
    }

    private func collect(_ node: FunctionDeclSyntax) {
        guard node.genericParameterClause == nil, node.genericWhereClause == nil else {
            unsupported.append("generic requirement \(node.name.text)")
            return
        }
        guard node.signature.effectSpecifiers?.asyncSpecifier != nil else {
            unsupported.append("synchronous requirement \(node.name.text)")
            return
        }
        var parameters: [TestDoubleFunction.Parameter] = []
        for (index, parameter) in node.signature.parameterClause.parameters.enumerated() {
            guard parameter.ellipsis == nil,
                  parameter.defaultValue == nil,
                  !parameter.type.trimmedDescription.hasPrefix("inout ") else {
                unsupported.append("unsupported parameter shape in \(node.name.text)")
                return
            }
            let localName: String
            if let second = parameter.secondName {
                localName = second.text
            } else if parameter.firstName.text == "_" {
                localName = "argument\(index + 1)"
            } else {
                localName = parameter.firstName.text
            }
            let declaration: String
            if parameter.firstName.text == "_", parameter.secondName == nil {
                declaration = "_ \(localName): \(parameter.type.trimmedDescription)"
            } else {
                declaration = parameter.trimmedDescription
            }
            parameters.append(
                TestDoubleFunction.Parameter(
                    declaration: declaration,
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
        guard output.hasPrefix("Tests/") || output.contains("/Tests/") else {
            return blocked("Managed test doubles must be written beneath a test source root.")
        }
        guard !policy.isProtected(output) else {
            return blocked("Output '\(output)' is protected by transformation policy.")
        }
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
        let locator = locators[0].1
        guard locator.unsupported.isEmpty else {
            return TransformationDraft(
                assessment: .blocked,
                ownership: .managed,
                operations: [],
                decisions: [],
                approvals: [],
                manualExtensionPoints: [],
                warnings: [],
                blockers: [
                    "derive-test-double@1 supports async, non-generic function requirements only: " +
                        locator.unsupported.sorted().joined(separator: "; ")
                ],
                introducedTypes: 0,
                introducedProtocols: 0
            )
        }
        guard !locator.functions.isEmpty else {
            return blocked("Protocol '\(protocolName)' has no supported async function requirements.")
        }
        let functionNames = locator.functions.map(\.name)
        guard Set(functionNames).count == functionNames.count else {
            return blocked(
                "derive-test-double@1 requires unique function names because handler storage and invocation counts are name-keyed."
            )
        }
        let destination = snapshot.projectRoot.appendingPathComponent(output)
        if FileManager.default.fileExists(atPath: destination.path) {
            let existing = try String(contentsOf: destination, encoding: .utf8)
            return existingOutputDraft(
                existing: existing,
                output: output,
                protocolName: protocolName,
                typeName: typeName,
                intentID: intent.id,
                imports: imports,
                functions: locator.functions
            )
        }
        let content = render(
            protocolName: protocolName,
            typeName: typeName,
            intentID: intent.id,
            imports: imports,
            functions: locator.functions
        )
        return TransformationDraft(
            assessment: .review,
            ownership: .managed,
            operations: [
                TransformationDraftOperation(
                    kind: .create,
                    path: output,
                    expectedSHA256: nil,
                    newContent: content,
                    affectedSymbols: [protocolName, typeName]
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

    private func existingOutputDraft(
        existing: String,
        output: String,
        protocolName: String,
        typeName: String,
        intentID: String,
        imports: [String],
        functions: [TestDoubleFunction]
    ) -> TransformationDraft {
        guard existing.contains("Recipe: \(descriptor.versionedID)"),
              existing.contains("Intent: \(intentID)") else {
            return blocked("Output '\(output)' already exists without matching SwiftAssist ownership provenance.")
        }
        let expected = render(
            protocolName: protocolName,
            typeName: typeName,
            intentID: intentID,
            imports: imports,
            functions: functions
        )
        guard existing != expected else { return satisfied() }
        return TransformationDraft(
            assessment: .review,
            ownership: .managed,
            operations: [
                TransformationDraftOperation(
                    kind: .replace,
                    path: output,
                    expectedSHA256: SHA256Digest.hexDigest(existing),
                    newContent: expected,
                    affectedSymbols: [protocolName, typeName]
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
        protocolName: String,
        typeName: String,
        intentID: String,
        imports: [String],
        functions: [TestDoubleFunction]
    ) -> String {
        var lines = [
            "// Generated by SwiftAssist.",
            "// Recipe: \(descriptor.versionedID)",
            "// Intent: \(intentID)",
            "// Content identity is bound by the transformation plan.",
            "// Do not edit directly.",
            ""
        ]
        lines.append(contentsOf: imports.sorted().map { "import \($0)" })
        if !imports.isEmpty { lines.append("") }
        lines.append("public actor \(typeName): \(protocolName) {")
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
