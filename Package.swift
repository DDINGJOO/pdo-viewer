// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PDOViewer",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PDOKit", targets: ["PDOKit"]),
        .executable(name: "pdoinfo", targets: ["pdoinfo"]),
    ],
    targets: [
        .target(name: "PDOKit"),
        .target(name: "PDORender", dependencies: ["PDOKit"]),
        .executableTarget(name: "pdoinfo", dependencies: ["PDOKit", "PDORender"]),
        .testTarget(name: "PDOKitTests", dependencies: ["PDOKit", "PDORender"]),
    ]
)
