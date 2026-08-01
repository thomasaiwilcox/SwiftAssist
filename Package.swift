// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SwiftAssist",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "swiftassist", targets: ["swiftassist"]),
        .executable(name: "strictswift", targets: ["swiftassist"]),
        .executable(name: "swiftassist-lsp", targets: ["SwiftAssistLSP"]),
        .executable(name: "strictswift-lsp", targets: ["SwiftAssistLSP"]),
        .library(name: "SwiftAssistCore", targets: ["SwiftAssistCore"]),
        .library(name: "StrictSwiftCore", targets: ["StrictSwiftCore"]),
        .plugin(name: "SwiftAssistPlugin", targets: ["SwiftAssistPlugin"]),
        .plugin(name: "StrictSwiftPlugin", targets: ["SwiftAssistPlugin"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-syntax.git", from: "600.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0"),
        .package(url: "https://github.com/apple/swift-system.git", from: "1.3.0"),
    ],
    targets: [
        .executableTarget(
            name: "swiftassist",
            dependencies: [
                "SwiftAssistCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/StrictSwiftCLI"
        ),
        .target(
            name: "SwiftAssistCore",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "Yams", package: "Yams"),
                .product(name: "SystemPackage", package: "swift-system"),
            ],
            path: "Sources/StrictSwiftCore"
        ),
        .target(
            name: "StrictSwiftCore",
            dependencies: ["SwiftAssistCore"],
            path: "Sources/StrictSwiftCoreCompatibility"
        ),
        .plugin(
            name: "SwiftAssistPlugin",
            capability: .buildTool(),
            dependencies: [
                .target(name: "swiftassist")
            ]
        ),
        .executableTarget(
            name: "SwiftAssistLSP",
            dependencies: [
                "SwiftAssistCore",
            ],
            path: "Sources/StrictSwiftLSP"
        ),
        .testTarget(
            name: "SwiftAssistTests",
            dependencies: ["SwiftAssistCore", "StrictSwiftCore"],
            path: "Tests/StrictSwiftTests"
        ),
    ]
)
