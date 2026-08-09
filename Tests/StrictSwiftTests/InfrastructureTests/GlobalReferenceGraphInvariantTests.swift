import Foundation
import XCTest
@testable import SwiftAssistCore

final class GlobalReferenceGraphInvariantTests: XCTestCase {
    func testLexicalParentDoesNotImplyInheritedSendableConformance() {
        let graph = GlobalReferenceGraph()
        let outer = makeSymbol(
            name: "Outer",
            qualifiedName: "Outer",
            kind: .class,
            file: "/outer.swift",
            line: 1
        )
        let nested = makeSymbol(
            name: "Nested",
            qualifiedName: "Outer.Nested",
            kind: .class,
            file: "/outer.swift",
            line: 2,
            parentID: outer.id
        )
        graph.registerSymbol(outer)
        graph.registerSymbol(nested)
        graph.addProtocolConformanceByName(type: outer.id, protocolName: "Sendable")

        XCTAssertTrue(graph.conformsToSendable(outer.id))
        XCTAssertFalse(
            graph.conformsToSendable(nested.id),
            "Lexical containment is not superclass inheritance"
        )
    }

    func testRegisteringSameIdentityReplacesEveryDeclarationIndex() {
        let graph = GlobalReferenceGraph()
        let oldParent = makeSymbol(
            name: "OldParent",
            qualifiedName: "OldParent",
            kind: .struct,
            file: "/old.swift",
            line: 1
        )
        let newParent = makeSymbol(
            name: "NewParent",
            qualifiedName: "NewParent",
            kind: .struct,
            file: "/new.swift",
            line: 1
        )
        let original = makeSymbol(
            name: "Original",
            qualifiedName: "OldParent.Original",
            kind: .function,
            file: "/old.swift",
            line: 2,
            parentID: oldParent.id
        )
        let replacement = Symbol(
            id: original.id,
            name: "Replacement",
            qualifiedName: "NewParent.Replacement",
            kind: original.kind,
            location: Location(
                file: URL(fileURLWithPath: "/new.swift"),
                line: 2,
                column: 1
            ),
            accessibility: .internal,
            attributes: [],
            parentID: newParent.id
        )
        graph.registerSymbol(oldParent)
        graph.registerSymbol(newParent)
        graph.registerSymbol(original)

        graph.registerSymbol(replacement)

        XCTAssertTrue(graph.symbols(named: "Original").isEmpty)
        XCTAssertTrue(graph.symbols(qualifiedName: "OldParent.Original").isEmpty)
        XCTAssertFalse(graph.symbols(inFile: URL(fileURLWithPath: "/old.swift")).contains(original))
        XCTAssertFalse(graph.directChildren(of: oldParent.id).contains(original))
        XCTAssertEqual(graph.symbols(named: "Replacement"), [replacement])
        XCTAssertEqual(graph.symbols(qualifiedName: "NewParent.Replacement"), [replacement])
        XCTAssertTrue(graph.symbols(inFile: URL(fileURLWithPath: "/new.swift")).contains(replacement))
        XCTAssertEqual(graph.directChildren(of: newParent.id), [replacement])

        let refreshedParent = Symbol(
            id: newParent.id,
            name: newParent.name,
            qualifiedName: newParent.qualifiedName,
            kind: newParent.kind,
            location: newParent.location,
            accessibility: .public,
            attributes: [],
            parentID: nil
        )
        graph.registerSymbol(refreshedParent)

        XCTAssertEqual(graph.directChildren(of: refreshedParent.id), [replacement])
        XCTAssertEqual(graph.symbols(named: refreshedParent.name), [refreshedParent])
        XCTAssertEqual(graph.symbolCount, 3)
    }

    func testDenseAmbiguousReferenceBuildRemainsConservative() throws {
        let targetCount = 128
        let callCount = 1_024
        let declarations = (0..<targetCount).map { index in
            "enum Namespace\(index) { static func target() {} }"
        }.joined(separator: "\n")
        let calls = Array(repeating: "target()", count: callCount)
            .joined(separator: "\n")
        let file = SourceFile(
            url: URL(fileURLWithPath: "/dense-reference-graph.swift"),
            source: """
            \(declarations)
            func caller() {
                \(calls)
            }
            """,
            moduleName: "TestModule"
        )
        let graph = GlobalReferenceGraph()
        let clock = ContinuousClock()
        let started = clock.now

        graph.build(from: [file])

        let duration = started.duration(to: clock.now)
        let caller = try XCTUnwrap(graph.symbols(named: "caller").first)
        let targets = Set(graph.symbols(named: "target").map(\.id))
        let resolvedTargets = graph.getReferences(caller.id).intersection(targets)
        XCTAssertEqual(targets.count, targetCount)
        XCTAssertEqual(resolvedTargets, targets)
        print(
            "global_reference_graph_dense targets=\(targetCount) calls=\(callCount) "
                + "duration=\(duration)"
        )
    }

    private func makeSymbol(
        name: String,
        qualifiedName: String,
        kind: SymbolKind,
        file: String,
        line: Int,
        parentID: SymbolID? = nil
    ) -> Symbol {
        Symbol(
            moduleName: "TestModule",
            name: name,
            qualifiedName: qualifiedName,
            kind: kind,
            location: Location(
                file: URL(fileURLWithPath: file),
                line: line,
                column: 1
            ),
            accessibility: .internal,
            parentID: parentID
        )
    }
}
