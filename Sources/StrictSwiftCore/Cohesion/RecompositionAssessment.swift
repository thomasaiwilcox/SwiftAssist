import Foundation

private struct RecompositionFamilyConstruction {
    let id: String
    let assessment: RecompositionAssessment
    let evidence: [String]
    let cautions: [String]
    let blockers: [String]
    let metrics: RecompositionMetrics
    let operations: [RecompositionOperation]
}

extension RecompositionPlanner {
    func assessAndRender(
        _ candidate: RecompositionCandidate,
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> (family: RecompositionFamily, operations: [RecompositionOperation]) {
        let context = makeAssessmentContext(
            candidate,
            topologyByPath: topologyByPath
        )

        var evidence = candidate.discoveryEvidence
        var cautions: [String] = []
        var blockers: [String] = []
        var protections: [String] = []

        validateContainedPaths(context, blockers: &blockers)
        collectProtections(context, protections: &protections)
        validateTopology(context, blockers: &blockers)
        validateMechanicalBoundaries(
            context,
            blockers: &blockers,
            protections: &protections
        )
        validateCollisionSafety(context, blockers: &blockers)

        validateDestination(
            context,
            cautions: &cautions,
            blockers: &blockers
        )

        let renderedContent = render(
            context,
            blockers: &blockers,
            protections: protections
        )

        let metrics = makeMetrics(
            context,
            renderedContent: renderedContent,
            blockers: &blockers
        )
        let assessment = makeAssessment(
            context,
            metrics: metrics,
            blockers: blockers,
            protections: protections,
            evidence: &evidence
        )

        let familyID = context.candidate.configuredFamily?.id ??
            Self.stableFamilyID(
                target: context.target,
                owner: context.candidate.owner,
                destination: context.candidate.destination
            )
        let operations = makeOperations(
            context,
            assessment: assessment,
            renderedContent: renderedContent,
            familyID: familyID
        )

        let family = makeFamily(
            context,
            topologyByPath: topologyByPath,
            construction: RecompositionFamilyConstruction(
                id: familyID,
                assessment: assessment,
                evidence: evidence,
                cautions: cautions,
                blockers: blockers + protections,
                metrics: metrics,
                operations: operations
            )
        )
        return (family, operations)
    }

    private func makeAssessmentContext(
        _ candidate: RecompositionCandidate,
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> RecompositionAssessmentContext {
        let members = candidate.inventories.sorted { $0.relativePath < $1.relativePath }
        let destinationInventory = members.first {
            $0.relativePath == candidate.destination
        }
        let topologies = members.compactMap { topologyByPath[$0.relativePath] }
        let target = candidate.configuredFamily?.target ??
            topologies.first?.target ?? "Unknown"
        let modules = members.map {
            Self.moduleName(
                for: $0,
                fallback: topologyByPath[$0.relativePath]?.target ?? target
            )
        }
        let module = Set(modules).count == 1 ? modules.first ?? "Unknown" : "Unknown"
        let provenance = topologies.map(\.provenance).min {
            Self.provenanceRank($0) < Self.provenanceRank($1)
        } ?? .conventional
        return RecompositionAssessmentContext(
            candidate: candidate,
            members: members,
            movingMembers: members.filter { $0.relativePath != candidate.destination },
            destinationInventory: destinationInventory,
            topologies: topologies,
            target: target,
            modules: modules,
            module: module,
            role: topologies.first?.role ?? .production,
            provenance: provenance,
            importSets: Set(members.map { Set($0.imports.map(\.source)) }),
            destinationDeclaresOwner: destinationInventory?.topLevelNominalNames
                .contains(candidate.owner) == true
        )
    }

    private func validateContainedPaths(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String]
    ) {
        do {
            _ = try topologyResolver.containedURL(
                for: context.candidate.destination,
                allowMissingLeaf: context.destinationInventory == nil
            )
            for member in context.members {
                _ = try topologyResolver.containedURL(for: member.relativePath)
            }
        } catch {
            blockers.append("A member or destination path escapes the project root.")
        }
    }

    private func collectProtections(
        _ context: RecompositionAssessmentContext,
        protections: inout [String]
    ) {
        if context.candidate.configuredFamily?.policy == .protected {
            protections.append("The project configuration marks this family as protected.")
        }
        if configuration.recomposition.protectedSymbols.contains(context.candidate.owner) {
            protections.append("The owner is listed in recomposition.protectedSymbols.")
        }
        if context.members.contains(where: {
            RecompositionTopologyResolver.matchesAny(
                $0.relativePath,
                patterns: configuration.recomposition.protectedPaths
            )
        }) {
            protections.append("At least one member matches recomposition.protectedPaths.")
        }
    }

    private func validateTopology(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String]
    ) {
        let targets = Set(context.topologies.map(\.target))
        if context.topologies.count != context.members.count || targets.count != 1 {
            blockers.append("Members do not have one resolved target.")
        }
        if let configuredTarget = context.candidate.configuredFamily?.target,
           targets != Set([configuredTarget]) {
            blockers.append(
                "Configured target '\(configuredTarget)' does not match authoritative member target membership."
            )
        }
        if Set(context.modules).count != 1 {
            blockers.append("Members do not have one resolved Swift module.")
        }
        if Set(context.topologies.map(\.role)).count != 1 {
            blockers.append("Members cross production and test roles.")
        }
        if context.topologies.contains(where: { !$0.isAuthoritative }) {
            blockers.append("Authoritative target membership is unavailable.")
        }
        let directories = Set(context.members.map {
            $0.sourceFile.url.deletingLastPathComponent().standardizedFileURL.path
        })
        if !context.candidate.directoryMoveApproved, directories.count != 1 {
            blockers.append("Inferred families may not cross directories.")
        }
    }

    private func validateMechanicalBoundaries(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String],
        protections: inout [String]
    ) {
        if context.members.contains(where: \.hasGeneratedBoundary) {
            protections.append("Generated source boundaries are preserved.")
        }
        if context.members.contains(where: \.hasPlatformCompilation) {
            protections.append("Platform or conditional-compilation boundaries are preserved.")
        }
        if context.members.contains(where: \.hasMacroBoundary) {
            protections.append("Macro expansion boundaries are preserved.")
        }
        if context.movingMembers.contains(where: \.hasSourceLocationLiteral) {
            blockers.append("A source-location literal would change value after moving.")
        }
        if context.movingMembers.contains(where: {
            RecompositionRenderer.hasUnsupportedImportComments(
                in: $0,
                owner: context.candidate.owner,
                layoutPolicy: configuration.recomposition.rewriteLayoutComments
            )
        }) {
            blockers.append(
                "A moved file has an import-attached comment that cannot be preserved mechanically."
            )
        }
        let movingItems = context.movingMembers.flatMap(\.items)
        if movingItems.contains(where: Self.isOperatorOrPrecedenceGroup) {
            blockers.append("Operator or precedence-group declarations cannot be recomposed.")
        }
        if movingItems.contains(where: Self.isTopLevelExecutableStatement) {
            blockers.append("Top-level executable statements cannot be recomposed.")
        }
        if !context.candidate.suggestionOnly,
           context.movingMembers.contains(where: { $0.movableItems.isEmpty }) {
            blockers.append(
                "A standalone import/comment anchor contains no declaration to move and cannot be deleted."
            )
        }
        if context.movingMembers.flatMap(\.extensionFacts).contains(where: {
            $0.hasConformance || $0.hasGenericWhereClause || $0.hasConditionalCompilation
        }) {
            protections.append("Conformance, conditional, and constrained extensions are intentional seams.")
        }
    }

    private func validateCollisionSafety(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String]
    ) {
        if Set(context.members.compactMap(\.legalHeader)).count > 1 {
            blockers.append("Legal headers differ across family members.")
        }
        if Self.hasPrivateCollision(context.members) {
            blockers.append("Moving declarations would combine duplicate private/fileprivate symbol names.")
        }
        if Self.hasTopLevelCollision(context.members) {
            blockers.append("Moving declarations would introduce a top-level name collision.")
        }
    }

    private func validateDestination(
        _ context: RecompositionAssessmentContext,
        cautions: inout [String],
        blockers: inout [String]
    ) {
        if context.importSets.count > 1 {
            cautions.append(
                "Import sets differ; semantic reference and overload-resolution verification is required."
            )
        }
        if !context.candidate.exactOwnerFamily {
            cautions.append(
                "This prefix cluster contains mixed owners or sibling declarations; review its responsibility boundary."
            )
        }
        if !context.destinationDeclaresOwner {
            cautions.append(
                "The destination does not declare the exact owner; the family cannot be automatically eligible."
            )
        }
        if context.destinationInventory == nil,
           context.candidate.configuredFamily == nil,
           !context.candidate.suggestionOnly {
            blockers.append("A destination may be created only by explicit family configuration.")
        }
        guard context.destinationInventory == nil,
              !context.candidate.suggestionOnly else {
            return
        }
        guard let topology = topologyResolver.authoritativeTopology(
            forNewPath: context.candidate.destination
        ) else {
            blockers.append(
                "Authoritative project-system membership is unavailable for the new destination."
            )
            return
        }
        if topology.target != context.target || topology.role != context.role {
            blockers.append(
                "The new destination does not belong to the family target and source role."
            )
        }
    }

    private func render(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String],
        protections: [String]
    ) -> String? {
        guard blockers.isEmpty,
              protections.isEmpty,
              !context.candidate.suggestionOnly else {
            return nil
        }
        switch RecompositionRenderer.render(
            candidate: context.candidate,
            destination: context.destinationInventory,
            layoutPolicy: configuration.recomposition.rewriteLayoutComments
        ) {
        case .success(let content):
            return content
        case .failure(let detail):
            blockers.append(detail)
            return nil
        }
    }

    private func makeMetrics(
        _ context: RecompositionAssessmentContext,
        renderedContent: String?,
        blockers: inout [String]
    ) -> RecompositionMetrics {
        let totalLines = context.members.reduce(0) { $0 + $1.lineCount }
        let outputLines = renderedContent?.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).count ?? totalLines
        let maximumLines = configuration.recomposition.maximumLines(in: configuration)
        if outputLines > maximumLines {
            blockers.append(
                "The destination would contain \(outputLines) lines, exceeding the configured \(maximumLines)-line limit."
            )
        }
        return RecompositionMetrics(
            sourceFileCountBefore: context.members.count,
            sourceFileCountAfter: renderedContent == nil && !context.candidate.suggestionOnly
                ? context.members.count
                : 1,
            totalLinesBefore: totalLines,
            destinationLinesAfter: outputLines
        )
    }

    private func makeAssessment(
        _ context: RecompositionAssessmentContext,
        metrics: RecompositionMetrics,
        blockers: [String],
        protections: [String],
        evidence: inout [String]
    ) -> RecompositionAssessment {
        if !blockers.isEmpty {
            return .blocked
        }
        if !protections.isEmpty {
            return .protected
        }
        guard context.candidate.exactOwnerFamily,
              context.destinationDeclaresOwner,
              context.importSets.count == 1,
              metrics.traversalReduction >= 2 else {
            return .review
        }
        evidence.append("Every automatic hard predicate is satisfied.")
        evidence.append("Source traversal decreases by \(metrics.traversalReduction) files.")
        return .automatic
    }

    private func makeFamily(
        _ context: RecompositionAssessmentContext,
        topologyByPath: [String: RecompositionResolvedTopology],
        construction: RecompositionFamilyConstruction
    ) -> RecompositionFamily {
        let members = context.members.map { inventory in
            let topology = topologyByPath[inventory.relativePath]
            return RecompositionMember(
                path: inventory.relativePath,
                sha256: inventory.sourceFile.contentSHA256,
                lineCount: inventory.lineCount,
                target: topology?.target ?? "Unknown",
                module: Self.moduleName(
                    for: inventory,
                    fallback: topology?.target ?? "Unknown"
                ),
                sourceRole: topology?.role ?? .production,
                ranges: inventory.items.map(\.range)
            )
        }
        return RecompositionFamily(
            id: construction.id,
            owner: context.candidate.owner,
            target: context.target,
            module: context.module,
            sourceRole: context.role,
            topologyProvenance: context.provenance,
            destination: context.candidate.destination,
            members: members,
            assessment: construction.assessment,
            evidence: construction.evidence.sorted(),
            cautions: construction.cautions.sorted(),
            blockers: construction.blockers.sorted(),
            metrics: construction.metrics,
            operationIDs: construction.operations.map(\.id).sorted()
        )
    }

    private func makeOperations(
        _ context: RecompositionAssessmentContext,
        assessment: RecompositionAssessment,
        renderedContent: String?,
        familyID: String
    ) -> [RecompositionOperation] {
        guard assessment == .automatic || assessment == .review,
              let renderedContent,
              context.destinationInventory?.source != renderedContent ||
                !context.movingMembers.isEmpty else {
            return []
        }
        let kind: RecompositionOperationKind =
            context.destinationInventory == nil ? .create : .replace
        var operations = [
            RecompositionOperation(
                id: "\(familyID):\(kind.rawValue):\(context.candidate.destination)",
                familyID: familyID,
                kind: kind,
                path: context.candidate.destination,
                expectedSHA256: context.destinationInventory?.sourceFile.contentSHA256,
                outputSHA256: SHA256Digest.hexDigest(renderedContent),
                newContent: renderedContent
            )
        ]
        operations.append(contentsOf: context.movingMembers.map { member in
            RecompositionOperation(
                id: "\(familyID):delete:\(member.relativePath)",
                familyID: familyID,
                kind: .delete,
                path: member.relativePath,
                expectedSHA256: member.sourceFile.contentSHA256
            )
        })
        return operations
    }

}
