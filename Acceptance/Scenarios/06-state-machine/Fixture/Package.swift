// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "StateMachineScenario",
    products: [.library(name: "Domain", targets: ["Domain"])],
    targets: [
        .target(name: "Generated", path: "Sources/Generated"),
        .target(name: "Domain", dependencies: ["Generated"]),
        .testTarget(name: "DomainTests", dependencies: ["Domain"]),
    ]
)
