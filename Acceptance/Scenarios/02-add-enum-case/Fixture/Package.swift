// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "EnumCaseScenario",
    products: [.library(name: "Domain", targets: ["Domain"])],
    targets: [
        .target(name: "Domain"),
        .testTarget(name: "DomainTests", dependencies: ["Domain"]),
    ]
)
