// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AimoMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AimoMac", targets: ["AimoMac"])
    ],
    targets: [
        .executableTarget(
            name: "AimoMac",
            path: "Sources/AimoMac"
        ),
        .testTarget(
            name: "AimoMacTests",
            dependencies: ["AimoMac"],
            path: "Tests/AimoMacTests"
        ),
    ]
)
