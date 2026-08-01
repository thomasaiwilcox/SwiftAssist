import Foundation
import SwiftSyntax
import SwiftParser
import SystemPackage

/// Represents a parsed Swift source file
/// SAFETY: @unchecked Sendable is safe because all stored properties (url, tree, symbols, imports)
/// are immutable after initialization. The _lock exists for potential future extensions.
public final class SourceFile: @unchecked Sendable {
    public let url: URL
    public let tree: SourceFileSyntax
    public let symbols: [Symbol]
    public let imports: [Import]
    private let sourceText: String
    private let sourceLocationConverter: SourceLocationConverter
    
    /// The module name this file belongs to
    public let moduleName: String
    /// Deployment role and target provenance determined during discovery.
    public let classification: SourceClassification
    
    /// Hash of the source content for caching
    public let contentHash: UInt64
    /// Cryptographic identity used to bind compiler evidence to exact bytes.
    public let contentSHA256: String
    /// File modification date at parse time
    public let modificationDate: Date
    /// File size in bytes
    public let fileSize: Int64
    
    /// Suppression tracker for inline comment-based suppression
    public let suppressionTracker: SuppressionTracker

    private let _lock = NSLock()
    private var _utf8LineStarts: [Int]?

    public init(
        url: URL,
        moduleName: String = "Unknown",
        classification: SourceClassification? = nil
    ) throws {
        self.url = url
        self.moduleName = moduleName
        // Discovery owns role classification. Directly constructed SourceFile values
        // (for example, programmatic rule tests) fail closed as production unless
        // their caller supplies authoritative classification metadata.
        self.classification = classification ?? .productionDefault
        let source = try String(contentsOf: url, encoding: .utf8)
        self.sourceText = source
        let tree = Parser.parse(source: source)
        self.tree = tree
        self.sourceLocationConverter = SourceLocationConverter(fileName: url.path, tree: tree)
        
        // Compute fingerprint data
        self.contentHash = FileFingerprint.fnv1aHash(source)
        self.contentSHA256 = SHA256Digest.hexDigest(source)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        self.modificationDate = attributes[.modificationDate] as? Date ?? Date()
        self.fileSize = attributes[.size] as? Int64 ?? Int64(source.utf8.count)
        
        // Parse suppression comments
        self.suppressionTracker = SuppressionTracker(source: source)

        let symbolCollector = SymbolCollector(
            fileURL: url,
            tree: tree,
            moduleName: moduleName,
            converter: sourceLocationConverter
        )
        symbolCollector.walk(tree)
        self.symbols = symbolCollector.symbols

        let importTracker = ImportTracker(
            fileURL: url,
            tree: tree,
            converter: sourceLocationConverter
        )
        importTracker.walk(tree)
        self.imports = importTracker.imports
    }

    /// Convenience initializer for testing
    public init(
        url: URL,
        source: String,
        moduleName: String = "Unknown",
        classification: SourceClassification? = nil
    ) {
        self.url = url
        self.moduleName = moduleName
        self.classification = classification ?? .productionDefault
        self.sourceText = source
        let tree = Parser.parse(source: source)
        self.tree = tree
        self.sourceLocationConverter = SourceLocationConverter(fileName: url.path, tree: tree)
        
        // Compute fingerprint data from source
        self.contentHash = FileFingerprint.fnv1aHash(source)
        self.contentSHA256 = SHA256Digest.hexDigest(source)
        self.modificationDate = Date()
        self.fileSize = Int64(source.utf8.count)
        
        // Parse suppression comments
        self.suppressionTracker = SuppressionTracker(source: source)

        let symbolCollector = SymbolCollector(
            fileURL: url,
            tree: tree,
            moduleName: moduleName,
            converter: sourceLocationConverter
        )
        symbolCollector.walk(tree)
        self.symbols = symbolCollector.symbols

        let importTracker = ImportTracker(
            fileURL: url,
            tree: tree,
            converter: sourceLocationConverter
        )
        importTracker.walk(tree)
        self.imports = importTracker.imports
    }
    
    /// Get the file fingerprint for caching
    public var fingerprint: FileFingerprint {
        return FileFingerprint(
            path: url.path,
            contentHash: contentHash,
            modificationDate: modificationDate,
            size: fileSize
        )
    }

    /// Get the absolute path as string
    public var path: String {
        url.path
    }

    /// Whether centralized discovery classified this source as test code.
    public var isTestSource: Bool {
        classification.role == .test
    }

    public var sourceRole: SourceRole { classification.role }
    public var targetName: String? { classification.targetName }

    /// Get the relative path from a base directory
    public func relativePath(from base: URL) -> String {
        // For now, return the path - relative path calculation is complex
        return url.path
    }

    /// Get the source code as string
    public func source() -> String {
        sourceText
    }

    /// Shared converter for infrastructure that needs bulk location lookups.
    /// Rule code should normally prefer the location helper methods below.
    var cachedLocationConverter: SourceLocationConverter {
        sourceLocationConverter
    }

    // MARK: - Location Helpers

    /// Get a Location from an AST position
    public func location(for position: AbsolutePosition) -> Location {
        let loc = sourceLocationConverter.location(for: position)
        return Location(
            file: url,
            line: loc.line,
            column: loc.column
        )
    }

    /// Converts a 1-indexed SwiftSyntax line and UTF-8 column to a byte offset.
    /// Line starts are built only for semantic analysis and then reused for all
    /// SourceKit queries in this file.
    public func utf8Offset(line: Int, column: Int) -> Int? {
        guard line > 0, column > 0 else { return nil }

        _lock.lock()
        defer { _lock.unlock() }

        if _utf8LineStarts == nil {
            var starts = [0]
            starts.reserveCapacity(max(1, sourceText.utf8.count / 40))
            for (offset, byte) in sourceText.utf8.enumerated() where byte == 0x0A {
                starts.append(offset + 1)
            }
            _utf8LineStarts = starts
        }

        guard let starts = _utf8LineStarts, line <= starts.count else {
            return nil
        }
        let offset = starts[line - 1] + column - 1
        let upperBound = line < starts.count ? starts[line] : sourceText.utf8.count
        return offset <= upperBound ? offset : nil
    }

    /// A declaration identifier suitable for a bounded SourceKit preflight.
    /// Symbol collection already ran during construction, so this does not
    /// walk or reparse the syntax tree.
    public func semanticPreflightLocation() -> (line: Int, column: Int)? {
        guard let symbol = symbols.sorted(by: {
            if $0.location.line != $1.location.line {
                return $0.location.line < $1.location.line
            }
            if $0.location.column != $1.location.column {
                return $0.location.column < $1.location.column
            }
            return $0.name < $1.name
        }).first else {
            return nil
        }

        let lines = sourceText.split(separator: "\n", omittingEmptySubsequences: false)
        guard symbol.location.line > 0, symbol.location.line <= lines.count else {
            return nil
        }
        let lineBytes = Array(lines[symbol.location.line - 1].utf8)
        let nameBytes = Array(symbol.name.utf8)
        guard !nameBytes.isEmpty, lineBytes.count >= nameBytes.count else {
            return nil
        }
        for start in 0...(lineBytes.count - nameBytes.count)
        where lineBytes[start..<(start + nameBytes.count)].elementsEqual(nameBytes) {
            return (symbol.location.line, start + 1)
        }
        return nil
    }
    
    /// Get a Location from a syntax node, skipping leading trivia (newlines, whitespace)
    /// This gives the actual position of the code, not including preceding whitespace
    public func location(of node: some SyntaxProtocol) -> Location {
        return location(for: node.positionAfterSkippingLeadingTrivia)
    }
    
    /// Get a Location for the end of a syntax node
    public func location(endOf node: some SyntaxProtocol) -> Location {
        return location(for: node.endPosition)
    }

    /// Find the location of a function by name
    public func locationOfFunction(named functionName: String) -> Location? {
        class FunctionFinder: SyntaxVisitor {
            let targetName: String
            var foundPosition: AbsolutePosition?

            init(targetName: String) {
                self.targetName = targetName
                super.init(viewMode: .sourceAccurate)
            }

            override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
                if node.name.text == targetName {
                    foundPosition = node.position
                    return .skipChildren
                }
                return .visitChildren
            }
        }

        let finder = FunctionFinder(targetName: functionName)
        finder.walk(tree)

        if let position = finder.foundPosition {
            return location(for: position)
        }

        return nil
    }
}
