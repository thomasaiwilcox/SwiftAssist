/// Byte ceilings for repository-controlled structured documents.
///
/// Compact control documents are human-authored, generation specifications
/// may enumerate large projects, and evidence or persisted state may contain
/// many findings and operations.
package enum StructuredDocumentLimits {
    package static let control = 2 * 1_024 * 1_024
    package static let evidenceGenerationSpec = 16 * 1_024 * 1_024
    package static let evidenceOrState = 64 * 1_024 * 1_024
}
