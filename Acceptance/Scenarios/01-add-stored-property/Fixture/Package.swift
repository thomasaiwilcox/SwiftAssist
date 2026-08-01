// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "StoredPropertyScenario",
    products: [.library(name: "Domain", targets: ["Domain"])],
    targets: [
        .target(name: "Domain"),
        .testTarget(name: "DomainTests", dependencies: ["Domain"]),
    ]
)
