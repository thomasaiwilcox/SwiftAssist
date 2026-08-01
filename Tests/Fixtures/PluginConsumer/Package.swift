// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StrictSwiftPluginConsumer",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../../..")
    ],
    targets: [
        .executableTarget(
            name: "PluginConsumer",
            plugins: [
                .plugin(name: "StrictSwiftPlugin", package: "StrictSwift")
            ]
        ),
        .testTarget(
            name: "PluginConsumerTests",
            dependencies: ["PluginConsumer"],
            plugins: [
                .plugin(name: "StrictSwiftPlugin", package: "StrictSwift")
            ]
        )
    ]
)
