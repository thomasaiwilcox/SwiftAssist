import Foundation
import XCTest
@testable import SwiftAssistCore

class GlobalReferenceGraphTestCase: XCTestCase {
    func createSymbol(
        name: String,
        qualifiedName: String,
        kind: SymbolKind,
        moduleName: String = "TestModule",
        file: String = "/test.swift",
        line: Int = 1,
        column: Int = 1,
        parentID: SymbolID? = nil
    ) -> Symbol {
        let location = Location(file: URL(fileURLWithPath: file), line: line, column: column)
        let id = SymbolID.create(
            moduleName: moduleName,
            qualifiedName: qualifiedName,
            kind: kind,
            filePath: file,
            line: line
        )
        return Symbol(
            id: id,
            name: name,
            qualifiedName: qualifiedName,
            kind: kind,
            location: location,
            accessibility: .internal,
            attributes: [],
            parentID: parentID
        )
    }

    func createReference(
        name: String,
        kind: ReferenceKind,
        file: String = "/test.swift",
        line: Int = 1,
        column: Int = 1,
        scopeContext: String = "",
        inferredBaseType: String? = nil
    ) -> SymbolReference {
        let location = Location(file: URL(fileURLWithPath: file), line: line, column: column)
        return SymbolReference(
            referencedName: name,
            fullExpression: name,
            kind: kind,
            location: location,
            scopeContext: scopeContext,
            inferredBaseType: inferredBaseType
        )
    }

    func createSourceFile(
        url: URL,
        source: String,
        moduleName: String = "TestModule"
    ) -> SourceFile {
        SourceFile(url: url, source: source, moduleName: moduleName)
    }
}
