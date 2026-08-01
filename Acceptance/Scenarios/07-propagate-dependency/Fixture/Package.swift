// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DependencyScenario",
    products: [.library(name: "App", targets: ["App"])],
    targets: [.target(name: "App"), .testTarget(name: "AppTests", dependencies: ["App"])]
)
