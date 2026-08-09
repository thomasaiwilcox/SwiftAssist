import Foundation

enum TransformationPathValidator {
    static func validate(_ path: String) throws {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("~"),
              standardized != ".",
              !path.split(separator: "/").contains(".."),
              !path.hasPrefix(".git/"),
              path != ".git" else {
            throw TransformationError.unsafePath(path)
        }
    }
}

enum TransformationIdentifier {
    static func isValid(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count),
              let first = value.utf8.first,
              let last = value.utf8.last,
              isASCIIAlphanumeric(first),
              isASCIIAlphanumeric(last) else {
            return false
        }
        return value.utf8.allSatisfy {
            isASCIIAlphanumeric($0) || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    static func isValidRecipeIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty,
              value.first?.isLowercase == true,
              value.last?.isLetter == true || value.last?.isNumber == true,
              !value.contains("--") else {
            return false
        }
        return value.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
    }

    static func isValidVersionedRecipeReference(_ value: String) -> Bool {
        let components = value.split(separator: "@", omittingEmptySubsequences: false)
        guard components.count == 2,
              isValidRecipeIdentifier(String(components[0])),
              let version = Int(components[1]),
              version > 0 else {
            return false
        }
        return components[1] == Substring(String(version))
    }

    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) ||
            (byte >= 65 && byte <= 90) ||
            (byte >= 97 && byte <= 122)
    }
}
