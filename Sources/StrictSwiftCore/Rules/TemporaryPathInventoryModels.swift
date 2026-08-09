import SwiftSyntax

struct ScopedName: Hashable {
    let scope: Int
    let name: String
}

struct ScopedExpression {
    let scope: Int
    let expression: ExprSyntax
}

struct TupleFactoryMember: Hashable {
    let factory: ScopedName
    let member: String
}

struct TupleFactoryElement {
    let index: Int
    let member: String
}

struct ScopedCall {
    let scope: Int
    let name: String
    let arguments: [LabeledExprSyntax]
    let canResolvePrivateCallable: Bool
}

struct PathParameter {
    let localName: String
    let index: Int
}

struct PrivateCallable {
    let functionScope: Int
    let argumentLabels: [String?]
    let parameterTypes: [String]
    let defaultedParameterIndices: Set<Int>
    let parameters: [PathParameter]
}

struct InitializerCallable {
    let functionScope: Int
    let labels: [String?]
    let pathParameters: [PathParameter]
}

enum TemporaryPathScopeKind {
    case lexical
    case nominal
}
