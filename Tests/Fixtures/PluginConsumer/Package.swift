// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftAssistPluginConsumer",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "SwiftAssist", path: "../../..")
    ],
    targets: [
        .executableTarget(
            name: "PluginConsumer",
            plugins: [
                .plugin(name: "SwiftAssistPlugin", package: "SwiftAssist")
            ]
        ),
        .testTarget(
            name: "PluginConsumerTests",
            dependencies: ["PluginConsumer"],
            plugins: [
                .plugin(name: "SwiftAssistPlugin", package: "SwiftAssist")
            ]
        )
    ]
)
