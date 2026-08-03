import XCTest
import SwiftSyntax
import SwiftParser
@testable import SwiftAssistCore

final class GlobalReferenceGraphTests: XCTestCase {
    
    // MARK: - Test Helpers
    
    private func createSymbol(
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
        let id = SymbolID.create(moduleName: moduleName, qualifiedName: qualifiedName, kind: kind, filePath: file, line: line)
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
    
    private func createReference(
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
    
    private func createSourceFile(
        url: URL,
        source: String,
        moduleName: String = "TestModule"
    ) -> SourceFile {
        return SourceFile(url: url, source: source, moduleName: moduleName)
    }
    
    // MARK: - Symbol Registration Tests
    
    func testRegisterSymbol() {
        let graph = GlobalReferenceGraph()
        let symbol = createSymbol(name: "MyClass", qualifiedName: "MyClass", kind: .class)
        
        graph.registerSymbol(symbol)
        
        XCTAssertEqual(graph.symbolCount, 1)
        XCTAssertNotNil(graph.symbol(for: symbol.id))
        XCTAssertEqual(graph.symbol(for: symbol.id)?.name, "MyClass")
    }
    
    func testSymbolsByName() {
        let graph = GlobalReferenceGraph()
        let symbol1 = createSymbol(name: "Config", qualifiedName: "ModuleA.Config", kind: .struct, file: "/a.swift")
        let symbol2 = createSymbol(name: "Config", qualifiedName: "ModuleB.Config", kind: .struct, file: "/b.swift")
        
        graph.registerSymbol(symbol1)
        graph.registerSymbol(symbol2)
        
        let configs = graph.symbols(named: "Config")
        XCTAssertEqual(configs.count, 2)
    }
    
    func testSymbolsByQualifiedName() {
        let graph = GlobalReferenceGraph()
        let symbol = createSymbol(name: "Config", qualifiedName: "ModuleA.Config", kind: .struct)
        
        graph.registerSymbol(symbol)
        
        let results = graph.symbols(qualifiedName: "ModuleA.Config")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.name, "Config")
        
        let empty = graph.symbols(qualifiedName: "NonExistent.Config")
        XCTAssertTrue(empty.isEmpty)
    }
    
    func testSymbolsInScope() {
        let graph = GlobalReferenceGraph()
        let classSymbol = createSymbol(name: "MyClass", qualifiedName: "MyClass", kind: .class, line: 1)
        let method1 = createSymbol(name: "method1", qualifiedName: "MyClass.method1", kind: .function, line: 2)
        let method2 = createSymbol(name: "method2", qualifiedName: "MyClass.method2", kind: .function, line: 3)
        let otherFunc = createSymbol(name: "otherFunc", qualifiedName: "otherFunc", kind: .function, line: 4)
        
        graph.registerSymbol(classSymbol)
        graph.registerSymbol(method1)
        graph.registerSymbol(method2)
        graph.registerSymbol(otherFunc)
        
        let inClassScope = graph.symbolsInScope("MyClass")
        XCTAssertEqual(inClassScope.count, 3) // class + 2 methods
        XCTAssertTrue(inClassScope.contains { $0.name == "method1" })
        XCTAssertTrue(inClassScope.contains { $0.name == "method2" })
    }

    func testDirectChildrenUsesContainmentRatherThanNamePrefix() {
        let graph = GlobalReferenceGraph()
        let parent = createSymbol(name: "Parent", qualifiedName: "Parent", kind: .class, line: 1)
        let child = createSymbol(
            name: "work",
            qualifiedName: "Parent.work",
            kind: .function,
            line: 2,
            parentID: parent.id
        )
        let similarlyNamed = createSymbol(
            name: "other",
            qualifiedName: "ParentLike.other",
            kind: .function,
            line: 3
        )

        graph.registerSymbol(parent)
        graph.registerSymbol(child)
        graph.registerSymbol(similarlyNamed)

        XCTAssertEqual(graph.directChildren(of: parent.id).map(\.id), [child.id])
        XCTAssertTrue(graph.directChildren(of: similarlyNamed.id).isEmpty)
    }
    
    func testSymbolsInFile() {
        let graph = GlobalReferenceGraph()
        let file1 = URL(fileURLWithPath: "/file1.swift")
        let file2 = URL(fileURLWithPath: "/file2.swift")
        
        let symbol1 = createSymbol(name: "A", qualifiedName: "A", kind: .class, file: "/file1.swift")
        let symbol2 = createSymbol(name: "B", qualifiedName: "B", kind: .class, file: "/file1.swift", line: 2)
        let symbol3 = createSymbol(name: "C", qualifiedName: "C", kind: .class, file: "/file2.swift")
        
        graph.registerSymbol(symbol1)
        graph.registerSymbol(symbol2)
        graph.registerSymbol(symbol3)
        
        let file1Symbols = graph.symbols(inFile: file1)
        XCTAssertEqual(file1Symbols.count, 2)
        
        let file2Symbols = graph.symbols(inFile: file2)
        XCTAssertEqual(file2Symbols.count, 1)
    }
    
    // MARK: - Edge Management Tests
    
    func testAddEdge() {
        let graph = GlobalReferenceGraph()
        let classA = createSymbol(name: "A", qualifiedName: "A", kind: .class, line: 1)
        let classB = createSymbol(name: "B", qualifiedName: "B", kind: .class, line: 2)
        
        graph.registerSymbol(classA)
        graph.registerSymbol(classB)
        graph.addEdge(from: classA.id, to: classB.id)
        
        XCTAssertEqual(graph.edgeCount, 1)
        XCTAssertTrue(graph.getReferences(classA.id).contains(classB.id))
        XCTAssertTrue(graph.getReferencedBy(classB.id).contains(classA.id))
        XCTAssertEqual(graph.getUniquelyResolvedReferences(classA.id), [classB.id])
        XCTAssertEqual(graph.getUniquelyResolvedReferencedBy(classB.id), [classA.id])
    }
    
    func testBidirectionalEdges() {
        let graph = GlobalReferenceGraph()
        let classA = createSymbol(name: "A", qualifiedName: "A", kind: .class, line: 1)
        let classB = createSymbol(name: "B", qualifiedName: "B", kind: .class, line: 2)
        
        graph.registerSymbol(classA)
        graph.registerSymbol(classB)
        graph.addEdge(from: classA.id, to: classB.id)
        graph.addEdge(from: classB.id, to: classA.id)
        
        XCTAssertEqual(graph.edgeCount, 2)
        XCTAssertTrue(graph.getReferences(classA.id).contains(classB.id))
        XCTAssertTrue(graph.getReferences(classB.id).contains(classA.id))
    }
    
    // MARK: - Protocol Conformance Tests
    
    func testProtocolConformance() {
        let graph = GlobalReferenceGraph()
        
        let protocolSymbol = createSymbol(name: "MyProtocol", qualifiedName: "MyProtocol", kind: .protocol, line: 1)
        let classSymbol = createSymbol(name: "MyClass", qualifiedName: "MyClass", kind: .class, line: 5)
        
        graph.registerSymbol(protocolSymbol)
        graph.registerSymbol(classSymbol)
        graph.addProtocolConformance(type: classSymbol.id, protocol: protocolSymbol.id)
        
        let conformedProtocols = graph.getConformedProtocols(classSymbol.id)
        XCTAssertEqual(conformedProtocols.count, 1)
        XCTAssertTrue(conformedProtocols.contains(protocolSymbol.id))
    }
    
    func testProtocolImplementation() {
        let graph = GlobalReferenceGraph()
        
        let protocolSymbol = createSymbol(name: "MyProtocol", qualifiedName: "MyProtocol", kind: .protocol, line: 1)
        let protocolMethod = createSymbol(
            name: "doSomething",
            qualifiedName: "MyProtocol.doSomething",
            kind: .function,
            line: 2,
            parentID: protocolSymbol.id
        )
        
        let classSymbol = createSymbol(name: "MyClass", qualifiedName: "MyClass", kind: .class, line: 5)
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
        
        graph.addProtocolImplementation(protocolMethod: protocolMethod.id, implementingMethod: classMethod.id)
        
        let implementations = graph.getImplementingMethods(protocolMethod.id)
        XCTAssertEqual(implementations.count, 1)
        XCTAssertTrue(implementations.contains(classMethod.id))
    }
    
    func testGetProtocolRequirements() {
        let graph = GlobalReferenceGraph()
        
        let protocolSymbol = createSymbol(name: "MyProtocol", qualifiedName: "MyProtocol", kind: .protocol, line: 1)
        let method1 = createSymbol(
            name: "method1",
            qualifiedName: "MyProtocol.method1",
            kind: .function,
            line: 2,
            parentID: protocolSymbol.id
        )
        let property1 = createSymbol(
            name: "value",
            qualifiedName: "MyProtocol.value",
            kind: .variable,
            line: 3,
            parentID: protocolSymbol.id
        )
        
        graph.registerSymbol(protocolSymbol)
        graph.registerSymbol(method1)
        graph.registerSymbol(property1)
        
        let requirements = graph.getProtocolRequirements(protocolSymbol.id)
        XCTAssertEqual(requirements.count, 2)
        XCTAssertTrue(requirements.contains { $0.name == "method1" })
        XCTAssertTrue(requirements.contains { $0.name == "value" })
    }
    
    // MARK: - Associated Type Tests
    
    func testAssociatedTypeBinding() {
        let graph = GlobalReferenceGraph()
        
        let intType = createSymbol(name: "Int", qualifiedName: "Int", kind: .struct, line: 1)
        let conformingType = createSymbol(name: "IntContainer", qualifiedName: "IntContainer", kind: .struct, line: 5)
        
        graph.registerSymbol(intType)
        graph.registerSymbol(conformingType)
        
        graph.addAssociatedTypeBinding(
            conformingType: conformingType.id,
            associatedTypeName: "Element",
            concreteType: intType.id
        )
        
        let binding = graph.getAssociatedTypeBinding(conformingType.id, associatedType: "Element")
        XCTAssertEqual(binding, intType.id)
        
        let noBinding = graph.getAssociatedTypeBinding(conformingType.id, associatedType: "NonExistent")
        XCTAssertNil(noBinding)
    }
    
    // MARK: - Conditional Conformance Tests
    
    func testConditionalConformance() {
        let graph = GlobalReferenceGraph()
        
        let arrayType = createSymbol(name: "Array", qualifiedName: "Array", kind: .struct, line: 1)
        graph.registerSymbol(arrayType)
        
        let conformance = ConditionalConformance(
            conformingTypeID: arrayType.id,
            protocolName: "Equatable",
            requirements: [.conformance(typeParam: "Element", protocolName: "Equatable")],
            location: Location(file: URL(fileURLWithPath: "/test.swift"), line: 10, column: 1)
        )
        
        graph.addConditionalConformance(conformance)
        
        let conformances = graph.getConditionalConformances(arrayType.id)
        XCTAssertEqual(conformances.count, 1)
        XCTAssertEqual(conformances.first?.protocolName, "Equatable")
        XCTAssertEqual(conformances.first?.requirements.count, 1)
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
        let req1 = WhereRequirement.conformance(typeParam: "T", protocolName: "Equatable")
        let req2 = WhereRequirement.conformance(typeParam: "T", protocolName: "Equatable")
        let req3 = WhereRequirement.sameType(typeParam: "T", concreteType: "Int")
        
        XCTAssertEqual(req1, req2)
        XCTAssertNotEqual(req1, req3)
    }
    
    // MARK: - Reference Resolution Tests
    
    func testResolveReferenceByName() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let classSymbol = createSymbol(name: "MyClass", qualifiedName: "MyClass", kind: .class)
        graph.registerSymbol(classSymbol)
        
        let file = SourceFile(url: url, source: "", moduleName: "TestModule")
        
        let ref = createReference(name: "MyClass", kind: .typeReference)
        let resolved = graph.resolveReference(ref, fromFile: file)
        
        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved.first, classSymbol.id)
    }
    
    func testResolveReferenceKindCompatibility() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let classSymbol = createSymbol(name: "Thing", qualifiedName: "Thing", kind: .class, line: 1)
        let funcSymbol = createSymbol(name: "Thing", qualifiedName: "thing", kind: .function, line: 2)
        
        graph.registerSymbol(classSymbol)
        graph.registerSymbol(funcSymbol)
        
        let file = SourceFile(url: url, source: "", moduleName: "TestModule")
        
        // Type reference should match class
        let typeRef = createReference(name: "Thing", kind: .typeReference)
        let typeResolved = graph.resolveReference(typeRef, fromFile: file)
        XCTAssertTrue(typeResolved.contains(classSymbol.id))
        
        // Function call should match function
        let funcRef = createReference(name: "Thing", kind: .functionCall)
        let funcResolved = graph.resolveReference(funcRef, fromFile: file)
        XCTAssertTrue(funcResolved.contains(funcSymbol.id))
    }
    
    func testResolveReferenceWithInferredBaseType() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let classA = createSymbol(name: "MyClass", qualifiedName: "MyClass", kind: .class, line: 1)
        let methodA = createSymbol(name: "doWork", qualifiedName: "MyClass.doWork", kind: .function, line: 2)
        let methodB = createSymbol(name: "doWork", qualifiedName: "OtherClass.doWork", kind: .function, line: 3)
        
        graph.registerSymbol(classA)
        graph.registerSymbol(methodA)
        graph.registerSymbol(methodB)
        
        let file = SourceFile(url: url, source: "", moduleName: "TestModule")
        
        // Reference with inferred base type should prefer matching type
        let ref = createReference(name: "doWork", kind: .functionCall, inferredBaseType: "MyClass")
        let resolved = graph.resolveReference(ref, fromFile: file)
        
        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved.first, methodA.id)
    }

    func testResolveReferenceUsesSameOrContainingLexicalScope() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        let sameScope = createSymbol(
            name: "doWork",
            qualifiedName: "First.doWork",
            kind: .function,
            line: 1
        )
        let nestedContainingScope = createSymbol(
            name: "prepare",
            qualifiedName: "First.prepare",
            kind: .function,
            line: 2
        )
        let siblingScope = createSymbol(
            name: "doWork",
            qualifiedName: "Second.doWork",
            kind: .function,
            line: 3
        )
        graph.registerSymbol(sameScope)
        graph.registerSymbol(nestedContainingScope)
        graph.registerSymbol(siblingScope)
        let file = SourceFile(url: url, source: "", moduleName: "TestModule")

        let sameScopeReference = createReference(
            name: "doWork",
            kind: .functionCall,
            scopeContext: "First.caller"
        )
        XCTAssertEqual(
            graph.resolveReference(sameScopeReference, fromFile: file),
            [sameScope.id]
        )

        let nestedReference = createReference(
            name: "prepare",
            kind: .functionCall,
            scopeContext: "First.Nested.caller"
        )
        XCTAssertEqual(
            graph.resolveReference(nestedReference, fromFile: file),
            [nestedContainingScope.id]
        )
    }
    
    func testUnresolvedReference() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let source = """
        class MyClass {
            func test() {
                nonExistentFunction()
            }
        }
        """
        
        let file = createSourceFile(url: url, source: source)
        graph.build(from: [file])
        
        // There should be unresolved references
        XCTAssertFalse(graph.unresolvedReferences.isEmpty)
    }
    
    // MARK: - Graph Construction Tests
    
    func testBuildFromSourceFiles() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let source = """
        class MyClass {
            var value: Int = 0
            func getValue() -> Int {
                return value
            }
        }
        """
        
        let file = createSourceFile(url: url, source: source)
        graph.build(from: [file])
        
        XCTAssertGreaterThan(graph.symbolCount, 0)
        
        // Check that class is registered
        let classes = graph.symbols(named: "MyClass")
        XCTAssertEqual(classes.count, 1)
        
        // Check that method is registered
        let methods = graph.symbols(named: "getValue")
        XCTAssertEqual(methods.count, 1)
    }

    func testBuildReplacesPreviousGraphState() {
        let graph = GlobalReferenceGraph()
        let first = createSourceFile(
            url: URL(fileURLWithPath: "/first.swift"),
            source: "class First {}"
        )
        let second = createSourceFile(
            url: URL(fileURLWithPath: "/second.swift"),
            source: "class Second {}"
        )

        graph.build(from: [first])
        graph.build(from: [second])

        XCTAssertTrue(graph.symbols(named: "First").isEmpty)
        XCTAssertEqual(graph.symbols(named: "Second").count, 1)
    }

    func testAmbiguousResolutionIsConservativeButNotUnique() throws {
        let file = createSourceFile(
            url: URL(fileURLWithPath: "/ambiguous.swift"),
            source: """
            struct First { let identifier: String }
            struct Second { let identifier: String }
            struct Consumer {
                func consume(_ identifier: String) {
                    _ = identifier
                }
            }
            """
        )
        let graph = GlobalReferenceGraph()

        graph.build(from: [file])

        let consume = try XCTUnwrap(graph.symbols(named: "consume").first)
        let identifierIDs = Set(graph.symbols(named: "identifier").map(\.id))
        XCTAssertTrue(identifierIDs.isSubset(of: graph.getReferences(consume.id)))
        XCTAssertTrue(graph.getUniquelyResolvedReferences(consume.id).isEmpty)
    }

    func testStaticReferenceExistsWithoutRegisteredContainingSymbol() throws {
        let url = URL(fileURLWithPath: "/local-function.swift")
        let file = createSourceFile(
            url: url,
            source: """
            struct Renderer {
                func render() {
                    func local() { helper() }
                    local()
                }
                private func helper() {}
            }
            """
        )
        let graph = GlobalReferenceGraph()

        graph.build(from: [file])

        let helper = try XCTUnwrap(graph.symbols(named: "helper").first)
        XCTAssertTrue(graph.hasStaticReference(to: helper.id))
    }
    
    func testBuildWithProtocolConformance() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let source = """
        protocol Greeter {
            func greet()
        }
        
        class Person: Greeter {
            func greet() {
                print("Hello")
            }
        }
        """
        
        let file = createSourceFile(url: url, source: source)
        graph.build(from: [file])
        
        // Find the protocol and class
        let protocols = graph.symbols(named: "Greeter")
        let classes = graph.symbols(named: "Person")
        
        XCTAssertEqual(protocols.count, 1)
        XCTAssertEqual(classes.count, 1)
        
        // Check conformance relationship
        if let personClass = classes.first {
            let conformed = graph.getConformedProtocols(personClass.id)
            XCTAssertGreaterThan(conformed.count, 0)
        }
    }
    
    // MARK: - Incremental Update Tests
    
    func testAddFile() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let source = """
        class NewClass {
            func newMethod() {}
        }
        """
        
        let file = createSourceFile(url: url, source: source)
        
        XCTAssertEqual(graph.symbolCount, 0)
        
        graph.addFile(file)
        
        XCTAssertGreaterThan(graph.symbolCount, 0)
        XCTAssertEqual(graph.symbols(named: "NewClass").count, 1)
    }

    func testAddFileBuildsProtocolConformanceState() throws {
        let graph = GlobalReferenceGraph()
        let file = createSourceFile(
            url: URL(fileURLWithPath: "/incremental-conformance.swift"),
            source: """
            protocol Marker {}
            struct Incremental: Marker {}
            """
        )

        graph.addFile(file)

        let type = try XCTUnwrap(graph.symbols(named: "Incremental").first)
        let marker = try XCTUnwrap(graph.symbols(named: "Marker").first)
        XCTAssertEqual(graph.getConformedProtocols(type.id), [marker.id])
        XCTAssertEqual(graph.getConformedProtocolNames(type.id), ["Marker"])
    }

    func testAddingNamedConformanceInvalidatesSendableCache() {
        let graph = GlobalReferenceGraph()
        let type = createSymbol(name: "Payload", qualifiedName: "Payload", kind: .struct)
        graph.registerSymbol(type)

        XCTAssertFalse(graph.conformsToSendable(type.id))
        graph.addProtocolConformanceByName(type: type.id, protocolName: "Sendable")

        XCTAssertTrue(graph.conformsToSendable(type.id))
    }

    func testReplacingFileRemovesStaleConformanceAndSendableCache() throws {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/payload.swift")
        let sendable = createSourceFile(url: url, source: "struct Payload: Sendable {}")
        graph.addFile(sendable)
        let original = try XCTUnwrap(graph.symbols(named: "Payload").first)
        XCTAssertTrue(graph.conformsToSendable(original.id))

        graph.addFile(createSourceFile(url: url, source: "struct Payload {}"))

        let replacement = try XCTUnwrap(graph.symbols(named: "Payload").first)
        XCTAssertEqual(replacement.id, original.id)
        XCTAssertFalse(graph.conformsToSendable(replacement.id))
        XCTAssertTrue(graph.getConformedProtocolNames(replacement.id).isEmpty)
    }
    
    func testRemoveFile() throws {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        let external = createSymbol(
            name: "External",
            qualifiedName: "External",
            kind: .class,
            file: "/external.swift"
        )
        graph.registerSymbol(external)
        
        let source = """
        class ToRemove {
            func method() {}
        }
        """
        
        let file = createSourceFile(url: url, source: source)
        graph.addFile(file)
        let toRemove = try XCTUnwrap(graph.symbols(named: "ToRemove").first)
        graph.addEdge(from: toRemove.id, to: external.id)

        XCTAssertEqual(graph.symbols(named: "ToRemove").count, 1)
        XCTAssertEqual(graph.getUniquelyResolvedReferencedBy(external.id), [toRemove.id])
        XCTAssertEqual(graph.getCouplingEdges(for: external.id).referencedBy, [toRemove.id])
        
        graph.removeFile(url)
        
        XCTAssertEqual(graph.symbols(named: "ToRemove").count, 0)
        XCTAssertEqual(graph.symbols(inFile: url).count, 0)
        XCTAssertTrue(graph.getUniquelyResolvedReferences(toRemove.id).isEmpty)
        XCTAssertTrue(graph.getUniquelyResolvedReferencedBy(external.id).isEmpty)
        XCTAssertTrue(graph.getCouplingEdges(for: toRemove.id).references.isEmpty)
        XCTAssertTrue(graph.getCouplingEdges(for: external.id).referencedBy.isEmpty)
    }
    
    func testUpdateFile() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        // Original file
        let source1 = """
        class OriginalClass {}
        """
        let file1 = createSourceFile(url: url, source: source1)
        graph.addFile(file1)
        
        XCTAssertEqual(graph.symbols(named: "OriginalClass").count, 1)
        XCTAssertEqual(graph.symbols(named: "UpdatedClass").count, 0)
        
        // Updated file
        let source2 = """
        class UpdatedClass {}
        """
        let file2 = createSourceFile(url: url, source: source2)
        graph.updateFile(file2)
        
        XCTAssertEqual(graph.symbols(named: "OriginalClass").count, 0)
        XCTAssertEqual(graph.symbols(named: "UpdatedClass").count, 1)
    }

    func testUpdatingDeclarationFileRebuildsIncomingEdgesFromUnchangedFiles() throws {
        let graph = GlobalReferenceGraph()
        let declarationURL = URL(fileURLWithPath: "/declaration.swift")
        let consumer = createSourceFile(
            url: URL(fileURLWithPath: "/consumer.swift"),
            source: """
            struct Consumer {
                func make() { _ = Dependency() }
            }
            """
        )
        graph.build(from: [
            createSourceFile(url: declarationURL, source: "struct Dependency {}"),
            consumer
        ])
        let makeBefore = try XCTUnwrap(graph.symbols(named: "make").first)
        let dependencyBefore = try XCTUnwrap(graph.symbols(named: "Dependency").first)
        XCTAssertTrue(graph.getReferences(makeBefore.id).contains(dependencyBefore.id))

        graph.updateFile(
            createSourceFile(
                url: declarationURL,
                source: """
                /// Updated documentation.
                struct Dependency {}
                """
            )
        )

        let makeAfter = try XCTUnwrap(graph.symbols(named: "make").first)
        let dependencyAfter = try XCTUnwrap(graph.symbols(named: "Dependency").first)
        XCTAssertTrue(graph.getReferences(makeAfter.id).contains(dependencyAfter.id))
    }
    
    func testClear() {
        let graph = GlobalReferenceGraph()
        let url = URL(fileURLWithPath: "/test.swift")
        
        let source = """
        class MyClass {}
        """
        
        let file = createSourceFile(url: url, source: source)
        graph.addFile(file)
        let first = createSymbol(name: "First", qualifiedName: "First", kind: .class, line: 10)
        let second = createSymbol(name: "Second", qualifiedName: "Second", kind: .class, line: 11)
        graph.registerSymbol(first)
        graph.registerSymbol(second)
        graph.addEdge(from: first.id, to: second.id)

        XCTAssertGreaterThan(graph.symbolCount, 0)
        XCTAssertFalse(graph.getUniquelyResolvedReferences(first.id).isEmpty)
        XCTAssertFalse(graph.getCouplingEdges(for: first.id).references.isEmpty)
        
        graph.clear()
        
        XCTAssertEqual(graph.symbolCount, 0)
        XCTAssertEqual(graph.edgeCount, 0)
        XCTAssertTrue(graph.getUniquelyResolvedReferences(first.id).isEmpty)
        XCTAssertTrue(graph.getUniquelyResolvedReferencedBy(second.id).isEmpty)
        XCTAssertTrue(graph.getCouplingEdges(for: first.id).references.isEmpty)
        XCTAssertTrue(graph.getCouplingEdges(for: second.id).referencedBy.isEmpty)
    }

    func testClearRemovesNamedConformanceAndSendableCache() {
        let graph = GlobalReferenceGraph()
        let type = createSymbol(name: "Payload", qualifiedName: "Payload", kind: .struct)
        graph.registerSymbol(type)
        graph.addProtocolConformanceByName(type: type.id, protocolName: "Sendable")
        XCTAssertTrue(graph.conformsToSendable(type.id))

        graph.clear()
        graph.registerSymbol(type)

        XCTAssertTrue(graph.getConformedProtocolNames(type.id).isEmpty)
        XCTAssertFalse(graph.conformsToSendable(type.id))
    }
    
    // MARK: - Statistics Tests
    
    func testSymbolCount() {
        let graph = GlobalReferenceGraph()
        
        XCTAssertEqual(graph.symbolCount, 0)
        
        let symbol = createSymbol(name: "A", qualifiedName: "A", kind: .class)
        graph.registerSymbol(symbol)
        
        XCTAssertEqual(graph.symbolCount, 1)
    }
    
    func testEdgeCount() {
        let graph = GlobalReferenceGraph()
        
        XCTAssertEqual(graph.edgeCount, 0)
        
        let a = createSymbol(name: "A", qualifiedName: "A", kind: .class, line: 1)
        let b = createSymbol(name: "B", qualifiedName: "B", kind: .class, line: 2)
        let c = createSymbol(name: "C", qualifiedName: "C", kind: .class, line: 3)
        
        graph.registerSymbol(a)
        graph.registerSymbol(b)
        graph.registerSymbol(c)
        
        graph.addEdge(from: a.id, to: b.id)
        graph.addEdge(from: a.id, to: c.id)
        graph.addEdge(from: b.id, to: c.id)
        
        XCTAssertEqual(graph.edgeCount, 3)
    }
}
