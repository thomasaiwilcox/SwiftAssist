import Foundation

/// Narrow T1 ownership-memory recipes. Every rendered token other than an
/// exact validated expression/identifier is owned by the recipe, keeping these
/// plans declarative and non-Turing-complete.
struct BoundedOwnershipMemoryRecipe: TransformationRecipe {
    enum Kind: Sendable {
        case strictMemorySafety
        case reserveCapacity
        case clearTransientStorage
        case boundCacheStorage
    }

    let kind: Kind
    let descriptor: TransformationDescriptor

    static let strictMemorySafety = BoundedOwnershipMemoryRecipe(
        kind: .strictMemorySafety,
        descriptor: descriptor(
            id: "enable-strict-memory-safety",
            title: "Enable strict memory safety",
            summary: "Adds the exact Xcode strict-memory-safety build setting at one explicitly anchored target configuration.",
            verifier: "strict-memory-safety-setting-present",
            fields: [
                siteFields(),
                .object("target", required: true, fields: [.string("name", required: true)]),
            ],
            example: """
            target: { name: App }
            site:
              path: App.xcodeproj/project.pbxproj
              anchor: "SWIFT_VERSION = 6.0;"
              indentation: "                "
            """
        )
    )

    static let reserveCapacity = BoundedOwnershipMemoryRecipe(
        kind: .reserveCapacity,
        descriptor: descriptor(
            id: "reserve-collection-capacity",
            title: "Reserve collection capacity",
            summary: "Adds an explicitly bounded capacity reservation at one exact source anchor.",
            verifier: "collection-capacity-decision-present",
            fields: [
                siteFields(),
                .object("collection", required: true, fields: [
                    .string("name", required: true),
                    .string("bound", required: true),
                ]),
                .strings("evidence"),
            ],
            example: """
            collection: { name: result, bound: values.count }
            site: { path: Sources/App/Builder.swift, anchor: "var result: [Item] = []", indentation: "    " }
            evidence: []
            """
        )
    )

    static let clearTransientStorage = BoundedOwnershipMemoryRecipe(
        kind: .clearTransientStorage,
        descriptor: descriptor(
            id: "clear-transient-storage-at-lifecycle",
            title: "Clear transient storage at lifecycle",
            summary: "Clears one explicitly named optional or collection property at an explicitly anchored lifecycle point.",
            verifier: "transient-storage-lifecycle-clear-present",
            fields: [
                siteFields(),
                .object("storage", required: true, fields: [
                    .string("property", required: true),
                    .string("action", required: true, allowed: ["nil", "remove-all"]),
                    .string("capacity", allowed: ["release", "retain"]),
                ]),
                .object("lifecycle", required: true, fields: [.string("event", required: true)]),
            ],
            example: """
            storage: { property: importBuffer, action: remove-all, capacity: release }
            lifecycle: { event: importFinished }
            site: { path: Sources/Import/Importer.swift, anchor: "func importFinished() {", indentation: "    " }
            """
        )
    )

    static let boundCacheStorage = BoundedOwnershipMemoryRecipe(
        kind: .boundCacheStorage,
        descriptor: descriptor(
            id: "bound-cache-storage",
            title: "Bound cache storage",
            summary: "Applies explicit NSCache count/cost bounds at one exact cache lifecycle anchor.",
            verifier: "cache-bound-declared",
            fields: [
                siteFields(),
                .object("cache", required: true, fields: [
                    .string("property", required: true),
                    TransformationIntentField("maximumCount", kind: .integer),
                    TransformationIntentField("maximumCostBytes", kind: .integer),
                    .string("eviction", required: true),
                    .string("memoryPressure", required: true),
                ]),
            ],
            example: """
            cache:
              property: searchCache
              maximumCount: 1000
              maximumCostBytes: 67108864
              eviction: cost-and-count
              memoryPressure: clear
            site: { path: Sources/Search/Cache.swift, anchor: "init() {", indentation: "    " }
            """
        )
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let insertion = try renderedInsertion(intent)
        let operations: [TransformationDraftOperation]
        if kind == .strictMemorySafety {
            operations = try planProjectFileInsertion(
                insertion,
                snapshot: snapshot,
                policy: policy
            )
        } else {
            operations = try BoundedSourceEditSupport.plan(
                insertions: [insertion],
                snapshot: snapshot,
                policy: policy
            )
        }
        if operations.isEmpty {
            return TransformationDraft(
                assessment: .automatic,
                ownership: .inPlace,
                operations: [],
                warnings: ["The exact declared ownership-memory policy is already present."]
            )
        }
        return TransformationDraft(
            assessment: .review,
            ownership: .inPlace,
            operations: operations,
            approvals: [TransformationApprovalRequirement(
                id: approvalID,
                reason: approvalReason
            )],
            warnings: performanceWarnings
        )
    }

    /// Xcode project files are deliberately absent from `WorkspaceSnapshot`'s
    /// parsed Swift sources. Keep this path exact and separately confined
    /// rather than weakening the source-edit helper for every recipe.
    private func planProjectFileInsertion(
        _ insertion: BoundedSourceInsertion,
        snapshot: WorkspaceSnapshot,
        policy: TransformationPolicy
    ) throws -> [TransformationDraftOperation] {
        guard !policy.isProtected(insertion.path) else {
            throw TransformationError.invalidIntent("declared project site '\(insertion.path)' is protected")
        }
        let root = snapshot.projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let url = try CampaignTransaction.containedURL(
            insertion.path,
            root: root,
            allowMissing: false
        )
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TransformationError.invalidIntent(
                "declared project site '\(insertion.path)' does not exist or cannot be read"
            )
        }
        guard let original = String(data: data, encoding: .utf8) else {
            throw TransformationError.invalidIntent(
                "declared project site '\(insertion.path)' is not UTF-8"
            )
        }
        let rendered = insertion.anchor + insertion.insertion
        if original.contains(rendered) { return [] }
        let ranges = occurrenceRanges(of: insertion.anchor, in: original)
        guard ranges.count == 1, let range = ranges.first else {
            throw TransformationError.invalidIntent(
                "anchor for '\(insertion.affectedSymbol)' must occur exactly once in '\(insertion.path)'"
            )
        }
        var updated = original
        updated.replaceSubrange(range, with: rendered)
        return [TransformationDraftOperation(
            kind: .replace,
            path: insertion.path,
            expectedSHA256: SHA256Digest.hexDigest(data),
            newContent: updated,
            affectedSymbols: [insertion.affectedSymbol]
        )]
    }

    private func occurrenceRanges(
        of needle: String,
        in source: String
    ) -> [Swift.Range<String.Index>] {
        var result: [Swift.Range<String.Index>] = []
        var cursor = source.startIndex
        while cursor < source.endIndex,
              let range = source.range(of: needle, range: cursor..<source.endIndex) {
            result.append(range)
            cursor = range.upperBound
        }
        return result
    }

    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        try BoundedSourceEditSupport.verify(
            insertions: [try renderedInsertion(intent)],
            projectRoot: projectRoot,
            checkName: descriptor.verificationContract.recipeVerifier ?? "ownership-memory-policy-present"
        )
    }

    private func renderedInsertion(_ intent: TransformationIntent) throws -> BoundedSourceInsertion {
        let site = try insertionSite(intent)
        let policy: RenderedPolicy
        switch kind {
        case .strictMemorySafety:
            policy = try strictMemorySafetyPolicy(intent, site: site)
        case .reserveCapacity:
            policy = try reserveCapacityPolicy(intent, indentation: site.indentation)
        case .clearTransientStorage:
            policy = try clearTransientStoragePolicy(intent, indentation: site.indentation)
        case .boundCacheStorage:
            policy = try boundCacheStoragePolicy(intent, indentation: site.indentation)
        }
        return BoundedSourceInsertion(
            path: site.path,
            anchor: site.anchor,
            insertion: policy.insertion,
            affectedSymbol: policy.affectedSymbol
        )
    }

    private func insertionSite(_ intent: TransformationIntent) throws -> InsertionSite {
        guard let path = intent.string("site.path"),
              let anchor = intent.string("site.anchor") else {
            throw TransformationError.invalidIntent("site.path and site.anchor are required")
        }
        try TransformationPathValidator.validate(path)
        guard !anchor.isEmpty, anchor.utf8.count <= 4096 else {
            throw TransformationError.invalidIntent("site.anchor must contain 1...4096 UTF-8 bytes")
        }
        let indentation = intent.string("site.indentation") ?? "    "
        try SyntaxRecipeSupport.validateIndentation(indentation, field: "site.indentation")
        return InsertionSite(path: path, anchor: anchor, indentation: indentation)
    }

    private func strictMemorySafetyPolicy(
        _ intent: TransformationIntent,
        site: InsertionSite
    ) throws -> RenderedPolicy {
        guard site.path.hasSuffix("project.pbxproj"),
              let target = intent.string("target.name"),
              !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TransformationError.invalidIntent(
                "strict memory safety requires target.name and a project.pbxproj site"
            )
        }
        return RenderedPolicy(
            insertion: "\n\(site.indentation)SWIFT_STRICT_MEMORY_SAFETY = YES;",
            affectedSymbol: target
        )
    }

    private func reserveCapacityPolicy(
        _ intent: TransformationIntent,
        indentation: String
    ) throws -> RenderedPolicy {
        guard let collection = intent.string("collection.name"),
              let bound = intent.string("collection.bound") else {
            throw TransformationError.invalidIntent(
                "collection.name and collection.bound are required"
            )
        }
        try SyntaxRecipeSupport.validateIdentifier(collection, field: "collection.name")
        try SyntaxRecipeSupport.validateExpression(bound, field: "collection.bound")
        return RenderedPolicy(
            insertion: "\n\(indentation)\(collection).reserveCapacity(\(bound))",
            affectedSymbol: collection
        )
    }

    private func clearTransientStoragePolicy(
        _ intent: TransformationIntent,
        indentation: String
    ) throws -> RenderedPolicy {
        guard let property = intent.string("storage.property"),
              let action = intent.string("storage.action"),
              let event = intent.string("lifecycle.event") else {
            throw TransformationError.invalidIntent(
                "storage property/action and lifecycle.event are required"
            )
        }
        guard action == "nil" || action == "remove-all" else {
            throw TransformationError.invalidIntent(
                "storage.action must be 'nil' or 'remove-all'"
            )
        }
        let capacity = intent.string("storage.capacity") ?? "release"
        guard capacity == "release" || capacity == "retain" else {
            throw TransformationError.invalidIntent(
                "storage.capacity must be 'release' or 'retain'"
            )
        }
        try SyntaxRecipeSupport.validateIdentifier(property, field: "storage.property")
        try SyntaxRecipeSupport.validateIdentifier(event, field: "lifecycle.event")
        let insertion = action == "nil"
            ? "\n\(indentation)\(property) = nil"
            : "\n\(indentation)\(property).removeAll(keepingCapacity: \(capacity == "retain"))"
        return RenderedPolicy(
            insertion: insertion,
            affectedSymbol: "\(event).\(property)"
        )
    }

    private func boundCacheStoragePolicy(
        _ intent: TransformationIntent,
        indentation: String
    ) throws -> RenderedPolicy {
        guard let property = intent.string("cache.property"),
              let eviction = intent.string("cache.eviction"),
              !eviction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let memoryPressure = intent.string("cache.memoryPressure"),
              !memoryPressure.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let cache = intent.object("cache") else {
            throw TransformationError.invalidIntent(
                "cache.property, cache.eviction, and cache.memoryPressure are required"
            )
        }
        try SyntaxRecipeSupport.validateIdentifier(property, field: "cache.property")
        let count = try optionalInteger("maximumCount", in: cache)
        let cost = try optionalInteger("maximumCostBytes", in: cache)
        guard count != nil || cost != nil,
              count.map({ $0 > 0 }) ?? true,
              cost.map({ $0 > 0 }) ?? true else {
            throw TransformationError.invalidIntent(
                "cache requires a positive maximumCount or maximumCostBytes"
            )
        }
        var lines: [String] = []
        if let count { lines.append("\(property).countLimit = \(count)") }
        if let cost { lines.append("\(property).totalCostLimit = \(cost)") }
        return RenderedPolicy(
            insertion: lines.map { "\n\(indentation)\($0)" }.joined(),
            affectedSymbol: property
        )
    }

    private func optionalInteger(
        _ key: String,
        in object: [String: IntentValue]
    ) throws -> Int? {
        guard let value = object[key] else { return nil }
        guard case .integer(let number) = value else {
            throw TransformationError.invalidIntent("cache.\(key) must be an integer")
        }
        return number
    }

    private struct InsertionSite {
        let path: String
        let anchor: String
        let indentation: String
    }

    private struct RenderedPolicy {
        let insertion: String
        let affectedSymbol: String
    }

    private var approvalID: String {
        switch kind {
        case .strictMemorySafety: "strict-memory-safety-target-policy"
        case .reserveCapacity: "collection-capacity-policy"
        case .clearTransientStorage: "transient-storage-lifecycle-policy"
        case .boundCacheStorage: "cache-bound-and-eviction-policy"
        }
    }

    private var approvalReason: String {
        switch kind {
        case .strictMemorySafety:
            "Target configuration and resulting unsafe-boundary obligations are explicit project policy."
        case .reserveCapacity:
            "Reservation timing and bound can change peak memory and must be explicitly accepted."
        case .clearTransientStorage:
            "Storage release timing, reuse, and retained-capacity behavior are lifecycle policy."
        case .boundCacheStorage:
            "Cache bounds, eviction, and memory-pressure behavior are product policy."
        }
    }

    private var performanceWarnings: [String] {
        switch kind {
        case .strictMemorySafety:
            ["This recipe proves only the declared setting; compiler project evidence must classify resulting unsafe sites."]
        case .reserveCapacity:
            ["Performance benefit is not established without matched compiler/runtime evidence; retained peak capacity may increase."]
        case .clearTransientStorage:
            ["Performance benefit is not established; this operation enforces the supplied lifecycle decision."]
        case .boundCacheStorage:
            ["Correctness after eviction and runtime footprint remain scenario-specific verification obligations."]
        }
    }

    private static func siteFields() -> TransformationIntentField {
        .object("site", required: true, fields: [
            .string("path", required: true),
            .string("anchor", required: true),
            .string("indentation"),
        ])
    }

    private static func descriptor(
        id: String,
        title: String,
        summary: String,
        verifier: String,
        fields: [TransformationIntentField],
        example: String
    ) -> TransformationDescriptor {
        TransformationDescriptor(
            id: id,
            version: 1,
            title: title,
            summary: summary,
            transformationClass: .explicitPolicy,
            requiredPlanningCapabilities: [.syntax],
            supportedOwnershipModes: [.inPlace],
            defaultAssessment: .review,
            supportedSourceRoles: [.production, .test],
            intentSchema: TransformationIntentSchemaDescriptor(fields: fields + [
                .string("ownership", required: true, allowed: ["in-place"]),
            ]),
            verificationContract: VerificationContractDescriptor(
                changeContract: .refactor,
                recipeVerifier: verifier,
                requiresParse: true,
                requiresBuild: true,
                requiresTests: true,
                requiresIdempotence: true
            ),
            architectureBudgets: ArchitectureBudgets(
                maximumFilesCreated: 0,
                maximumTypesIntroduced: 0,
                maximumProtocolsIntroduced: 0,
                maximumGeneratedLines: 8,
                maximumGeneratedBytes: 1024,
                maximumPublicAPIGrowth: 0
            ),
            intentExample: """
            schema: 1
            format: swiftassist-transformation-intent
            id: \(id)-intent
            recipe: \(id)@1
            \(example)
            ownership: in-place
            """
        )
    }
}
