// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Gozar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GozarCore", targets: ["GozarCore"]),
        .library(name: "GozarMCPKit", targets: ["GozarMCPKit"]),
        .executable(name: "vpn-router", targets: ["vpn-router"]),
        .executable(name: "gozarctl", targets: ["gozarctl"]),
        .executable(name: "gozar-mcp", targets: ["gozar-mcp"]),
        .executable(name: "Gozar", targets: ["Gozar"]),
    ],
    targets: [
        .target(name: "GozarCore"),
        .target(name: "GozarMCPKit"),
        .executableTarget(name: "vpn-router", dependencies: ["GozarCore"]),
        .executableTarget(name: "gozarctl", dependencies: ["GozarCore"]),
        .executableTarget(name: "gozar-mcp", dependencies: ["GozarMCPKit"]),
        .executableTarget(name: "Gozar", dependencies: ["GozarCore"]),
        .testTarget(name: "GozarCoreTests", dependencies: ["GozarCore"]),
        .testTarget(name: "GozarMCPKitTests", dependencies: ["GozarMCPKit"]),
    ]
)
