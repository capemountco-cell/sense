// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SenseKit",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "SenseKit", targets: ["SenseKit"])],
    targets: [
        .target(name: "SenseKit"),
        .testTarget(name: "SenseKitTests", dependencies: ["SenseKit"]),
    ]
)
