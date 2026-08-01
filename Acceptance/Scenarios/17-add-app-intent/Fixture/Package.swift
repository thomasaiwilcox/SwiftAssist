// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AppIntentScenario",
    platforms: [.macOS(.v14)],
    products: [.library(name: "IntentFeature", targets: ["IntentFeature"])],
    targets: [.target(name: "IntentFeature"), .testTarget(name: "IntentFeatureTests", dependencies: ["IntentFeature"])]
)
