import Foundation

enum TemporaryPathTypeClassifier {
    static func isPath(_ description: String) -> Bool {
        ["URL", "String", "NSString"].contains(nominalName(from: description))
    }

    static func canMatch(_ argumentType: String, parameterType: String) -> Bool {
        let parameter = nominalName(from: parameterType)
        let discriminatedTypes: Set<String> = ["String", "Data"]
        return !discriminatedTypes.contains(parameter) || argumentType == parameter
    }

    static func nominalName(from description: String) -> String {
        description
            .trimmingCharacters(in: CharacterSet(charactersIn: "?! "))
            .split(separator: ".")
            .last
            .map(String.init) ?? description
    }
}
