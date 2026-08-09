import Foundation
@testable import SwiftAssistCore
import XCTest

final class WorkspaceEvidenceOverlayTests: XCTestCase {
    func testVersionedOverlayIsStrictAndSnapshotBound() throws {
        let source = hash("source")
        let artifact = hash("artifact")
        let document = WorkspaceEvidenceOverlayDocument(
            producer: "semantic-adapter/1",
            sourceSnapshotSHA256: source,
            semanticRelations: [WorkspaceSemanticRelation(
                id: "call-1",
                kind: .calls,
                source: WorkspaceSemanticIdentity(kind: .declarationUSR, value: "s:caller"),
                destination: WorkspaceSemanticIdentity(kind: .declarationUSR, value: "s:callee"),
                coverage: .exact,
                supportingArtifactSHA256: artifact
            )],
            capabilityStatuses: [WorkspaceCapabilityStatus(
                capability: .semantic,
                availability: .available,
                provenance: .semantic,
                authoritative: true,
                detail: "Complete fixture coverage."
            )],
            supportingArtifactSHA256: [artifact]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(document)
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)

        let loaded = try WorkspaceEvidenceOverlayStore.load(
            from: url,
            expectedSourceSnapshotSHA256: source
        )
        XCTAssertEqual(loaded.overlay.semanticRelations.map(\.id), ["call-1"])
        XCTAssertThrowsError(try WorkspaceEvidenceOverlayStore.load(
            from: url,
            expectedSourceSnapshotSHA256: hash("different")
        )) { error in
            guard case WorkspaceEvidenceOverlayError.sourceMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["unknown"] = true
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        XCTAssertThrowsError(try WorkspaceEvidenceOverlayStore.load(
            from: url,
            expectedSourceSnapshotSHA256: source
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("unknown key"))
        }
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-workspace-evidence-\(UUID().uuidString).json")
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }
}
