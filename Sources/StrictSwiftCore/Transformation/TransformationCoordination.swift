import Foundation
import Yams

public struct TransformationSuiteRepository: Codable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let intents: [String]
}

public struct TransformationSuiteManifest: Codable, Hashable, Sendable {
    public let schema: Int
    public let format: String
    public let id: String
    public let repositories: [TransformationSuiteRepository]

    public static func load(from url: URL) throws -> TransformationSuiteManifest {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw TransformationError.invalidIntent("transformation suite exceeds 2 MiB")
        }
        let manifest = try YAMLDecoder().decode(
            TransformationSuiteManifest.self,
            from: data
        )
        guard manifest.schema == 1,
              manifest.format == "swiftassist-transformation-suite",
              TransformationIdentifier.isValid(manifest.id),
              !manifest.repositories.isEmpty,
              Set(manifest.repositories.map(\.id)).count == manifest.repositories.count,
              manifest.repositories.allSatisfy({ TransformationIdentifier.isValid($0.id) }) else {
            throw TransformationError.invalidIntent("invalid transformation suite manifest")
        }
        return manifest
    }
}

public struct TransformationSuitePlanResult: Encodable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let suiteID: String
    public let repositoryCount: Int
    public let intentCount: Int
    public let blockedCount: Int
    public let results: [TransformationPlanSummary]
    public let conflicts: TransformationConflictReport
}

public struct TransformationConflict: Codable, Hashable, Sendable {
    public let firstIntentID: String
    public let secondIntentID: String
    public let projectRootSHA256: String
    public let overlappingPaths: [String]
    public let overlappingSymbols: [String]
}

public struct TransformationConflictReport: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let planCount: Int
    public let conflicts: [TransformationConflict]
}

public struct TransformationCoordinator: Sendable {
    public init() {}

    public func planSuite(
        manifestURL: URL,
        outputRoot: URL
    ) async throws -> TransformationSuitePlanResult {
        let manifest = try TransformationSuiteManifest.load(from: manifestURL)
        let manifestRoot = manifestURL.deletingLastPathComponent().standardizedFileURL
        var summaries: [TransformationPlanSummary] = []
        var plans: [TransformationPlan] = []
        for repository in manifest.repositories.sorted(by: { $0.id < $1.id }) {
            let repositoryRoot = URL(fileURLWithPath: repository.path, relativeTo: manifestRoot)
                .standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: repositoryRoot.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                throw WorkspaceError.missingPath(repositoryRoot.path)
            }
            for intentPath in repository.intents.sorted() {
                let intentURL = URL(fileURLWithPath: intentPath, relativeTo: repositoryRoot)
                    .standardizedFileURL
                guard intentURL.path.hasPrefix(repositoryRoot.path + "/") else {
                    throw TransformationError.unsafePath(intentPath)
                }
                let intent = try TransformationIntent.load(from: intentURL)
                let planURL = outputRoot
                    .appendingPathComponent(manifest.id)
                    .appendingPathComponent(repository.id)
                    .appendingPathComponent(intent.id)
                    .appendingPathComponent("plan.json")
                let registry = try TransformationRegistry.discover(in: repositoryRoot)
                let (plan, summary) = try await TransformationEngine(registry: registry).plan(
                    intentURL: intentURL,
                    projectRoot: repositoryRoot,
                    outputPlanURL: planURL
                )
                plans.append(plan)
                summaries.append(summary)
            }
        }
        let conflicts = conflicts(in: plans)
        return TransformationSuitePlanResult(
            schemaVersion: 1,
            format: "agent-transformation-suite-plan",
            suiteID: manifest.id,
            repositoryCount: manifest.repositories.count,
            intentCount: summaries.count,
            blockedCount: summaries.filter {
                $0.status == .blocked || $0.status == .protected || $0.status == .decisionsRequired
            }.count,
            results: summaries.sorted { $0.intentID < $1.intentID },
            conflicts: conflicts
        )
    }

    public func conflicts(in plans: [TransformationPlan]) -> TransformationConflictReport {
        var conflicts: [TransformationConflict] = []
        let ordered = plans.sorted {
            ($0.projectRootSHA256, $0.intentID) < ($1.projectRootSHA256, $1.intentID)
        }
        for firstIndex in ordered.indices {
            for secondIndex in ordered.indices where secondIndex > firstIndex {
                let first = ordered[firstIndex]
                let second = ordered[secondIndex]
                guard first.projectRootSHA256 == second.projectRootSHA256 else { continue }
                let paths = Set(first.operations.map(\.path))
                    .intersection(second.operations.map(\.path))
                let symbols = Set(first.operations.flatMap(\.affectedSymbols))
                    .intersection(second.operations.flatMap(\.affectedSymbols))
                guard !paths.isEmpty || !symbols.isEmpty else { continue }
                conflicts.append(
                    TransformationConflict(
                        firstIntentID: first.intentID,
                        secondIntentID: second.intentID,
                        projectRootSHA256: first.projectRootSHA256,
                        overlappingPaths: paths.sorted(),
                        overlappingSymbols: symbols.sorted()
                    )
                )
            }
        }
        return TransformationConflictReport(
            schemaVersion: 1,
            format: "agent-transformation-conflicts",
            planCount: plans.count,
            conflicts: conflicts
        )
    }
}
