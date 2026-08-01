// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SwiftUIFeatureScenario",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Feature", targets: ["Feature"])],
    targets: [.target(name: "Feature"), .testTarget(name: "FeatureTests", dependencies: ["Feature"])]
)
