import Foundation
import XCTest
@testable import SwiftAssistCore

final class GlobalReferenceGraphConformanceTests: GlobalReferenceGraphTestCase {
    func testProtocolConformance() {
        let graph = GlobalReferenceGraph()
        let protocolSymbol = createSymbol(
            name: "MyProtocol",
            qualifiedName: "MyProtocol",
            kind: .protocol,
            line: 1
        )
        let classSymbol = createSymbol(
            name: "MyClass",
            qualifiedName: "MyClass",
            kind: .class,
            line: 5
        )

        graph.registerSymbol(protocolSymbol)
        graph.registerSymbol(classSymbol)
        graph.addProtocolConformance(type: classSymbol.id, protocol: protocolSymbol.id)

        XCTAssertEqual(graph.getConformedProtocols(classSymbol.id), [protocolSymbol.id])
    }

    func testProtocolImplementation() {
        let graph = GlobalReferenceGraph()
        let protocolSymbol = createSymbol(
            name: "MyProtocol",
            qualifiedName: "MyProtocol",
            kind: .protocol,
            line: 1
        )
        let protocolMethod = createSymbol(
            name: "doSomething",
            qualifiedName: "MyProtocol.doSomething",
            kind: .function,
            line: 2,
            parentID: protocolSymbol.id
        )
        let classSymbol = createSymbol(
            name: "MyClass",
            qualifiedName: "MyClass",
            kind: .class,
            line: 5
        )
        let classMethod = createSymbol(
            name: "doSomething",
            qualifiedName: "MyClass.doSomething",
            kind: .function,
            line: 6,
            parentID: classSymbol.id
        )

        graph.registerSymbol(protocolSymbol)
        graph.registerSymbol(protocolMethod)
        graph.registerSymbol(classSymbol)
        graph.registerSymbol(classMethod)
        graph.addProtocolImplementation(
            protocolMethod: protocolMethod.id,
            implementingMethod: classMethod.id
        )

        XCTAssertEqual(graph.getImplementingMethods(protocolMethod.id), [classMethod.id])
    }

    func testGetProtocolRequirements() {
        let graph = GlobalReferenceGraph()
        let protocolSymbol = createSymbol(
            name: "MyProtocol",
            qualifiedName: "MyProtocol",
            kind: .protocol,
            line: 1
        )
        let method = createSymbol(
            name: "method1",
            qualifiedName: "MyProtocol.method1",
            kind: .function,
            line: 2,
            parentID: protocolSymbol.id
        )
        let property = createSymbol(
            name: "value",
            qualifiedName: "MyProtocol.value",
            kind: .variable,
            line: 3,
            parentID: protocolSymbol.id
        )

        graph.registerSymbol(protocolSymbol)
        graph.registerSymbol(method)
        graph.registerSymbol(property)

        XCTAssertEqual(
            Set(graph.getProtocolRequirements(protocolSymbol.id).map(\.id)),
            Set([method.id, property.id])
        )
    }

    func testAssociatedTypeBinding() {
        let graph = GlobalReferenceGraph()
        let intType = createSymbol(name: "Int", qualifiedName: "Int", kind: .struct, line: 1)
        let conformingType = createSymbol(
            name: "IntContainer",
            qualifiedName: "IntContainer",
            kind: .struct,
            line: 5
        )

        graph.registerSymbol(intType)
        graph.registerSymbol(conformingType)
        graph.addAssociatedTypeBinding(
            conformingType: conformingType.id,
            associatedTypeName: "Element",
            concreteType: intType.id
        )

        XCTAssertEqual(
            graph.getAssociatedTypeBinding(conformingType.id, associatedType: "Element"),
            intType.id
        )
        XCTAssertNil(
            graph.getAssociatedTypeBinding(conformingType.id, associatedType: "NonExistent")
        )
    }

    func testConditionalConformance() {
        let graph = GlobalReferenceGraph()
        let arrayType = createSymbol(
            name: "Array",
            qualifiedName: "Array",
            kind: .struct,
            line: 1
        )
        graph.registerSymbol(arrayType)
        let conformance = ConditionalConformance(
            conformingTypeID: arrayType.id,
            protocolName: "Equatable",
            requirements: [.conformance(typeParam: "Element", protocolName: "Equatable")],
            location: Location(file: URL(fileURLWithPath: "/test.swift"), line: 10, column: 1)
        )

        graph.addConditionalConformance(conformance)

        XCTAssertEqual(graph.getConditionalConformances(arrayType.id), [conformance])
    }

    func testBuildParsesConditionalConformanceRequirements() throws {
        let file = createSourceFile(
            url: URL(fileURLWithPath: "/conditional-conformance.swift"),
            source: """
            protocol Marker {}
            struct Box<Element> {}
            extension Box: Marker where Element: Equatable, Element == Int {}
            """
        )
        let graph = GlobalReferenceGraph()

        graph.build(from: [file])

        let box = try XCTUnwrap(graph.symbols(named: "Box").first { $0.kind == .struct })
        let conformances = graph.getConditionalConformances(box.id)
        XCTAssertEqual(conformances.count, 1)
        XCTAssertEqual(conformances[0].protocolName, "Marker")
        XCTAssertEqual(conformances[0].location.line, 3)
        XCTAssertEqual(
            conformances[0].requirements,
            [
                .conformance(typeParam: "Element", protocolName: "Equatable"),
                .sameType(typeParam: "Element", concreteType: "Int")
            ]
        )
    }

    func testConditionalConformanceAbstainsForAmbiguousTypeName() {
        let first = createSourceFile(
            url: URL(fileURLWithPath: "/first.swift"),
            source: "struct Box<Element> {}",
            moduleName: "Module"
        )
        let second = createSourceFile(
            url: URL(fileURLWithPath: "/second.swift"),
            source: "struct Box<Element> {}",
            moduleName: "Module"
        )
        let extensionFile = createSourceFile(
            url: URL(fileURLWithPath: "/extension.swift"),
            source: "extension Box: Equatable where Element: Equatable {}",
            moduleName: "Module"
        )
        let graph = GlobalReferenceGraph()

        graph.build(from: [first, second, extensionFile])

        let boxes = graph.symbols(named: "Box").filter { $0.kind == .struct }
        XCTAssertEqual(boxes.count, 2)
        XCTAssertTrue(boxes.allSatisfy { graph.getConditionalConformances($0.id).isEmpty })
    }

    func testWhereRequirementEquality() {
        let conformance = WhereRequirement.conformance(
            typeParam: "T",
            protocolName: "Equatable"
        )
        let equalConformance = WhereRequirement.conformance(
            typeParam: "T",
            protocolName: "Equatable"
        )
        let sameType = WhereRequirement.sameType(typeParam: "T", concreteType: "Int")

        XCTAssertEqual(conformance, equalConformance)
        XCTAssertNotEqual(conformance, sameType)
    }

    func testBuildWithProtocolConformance() throws {
        let graph = GlobalReferenceGraph()
        let file = createSourceFile(
            url: URL(fileURLWithPath: "/test.swift"),
            source: """
            protocol Greeter {
                func greet()
            }

            class Person: Greeter {
                func greet() {
                    print("Hello")
                }
            }
            """
        )

        graph.build(from: [file])

        let greeter = try XCTUnwrap(graph.symbols(named: "Greeter").first)
        let person = try XCTUnwrap(graph.symbols(named: "Person").first)
        XCTAssertEqual(graph.getConformedProtocols(person.id), [greeter.id])
    }
}
