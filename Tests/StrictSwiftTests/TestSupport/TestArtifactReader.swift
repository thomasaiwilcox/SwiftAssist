import Foundation
@testable import SwiftAssistCore

let maximumTestArtifactBytes = 64 * 1_024 * 1_024

func readTestArtifact(
    from url: URL,
    maximumBytes: Int = maximumTestArtifactBytes
) throws -> Data {
    try BoundedFileReader.read(from: url, maximumBytes: maximumBytes)
}
