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
        .target(name: "PDOGuide", dependencies: ["PDOKit", "PDORender"]),
        .executableTarget(name: "PDOViewer", dependencies: ["PDOKit", "PDORender", "PDOGuide"]),
        .executableTarget(name: "pdoinfo", dependencies: ["PDOKit", "PDORender", "PDOGuide"]),
        .testTarget(name: "PDOKitTests", dependencies: ["PDOKit", "PDORender", "PDOGuide", "PDOViewer"]),
    ]
)
