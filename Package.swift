// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PDOViewer",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "PDOViewer", targets: ["PDOViewer"]),
        .library(name: "PDOKit", targets: ["PDOKit"]),
        .executable(name: "pdoinfo", targets: ["pdoinfo"]),
    ],
    targets: [
        .target(name: "PDOKit"),
        .target(name: "PDORender", dependencies: ["PDOKit"]),
        .executableTarget(name: "PDOViewer", dependencies: ["PDOKit", "PDORender"]),
        .executableTarget(name: "pdoinfo", dependencies: ["PDOKit", "PDORender"]),
        .testTarget(name: "PDOKitTests", dependencies: ["PDOKit", "PDORender"]),
    ]
)
