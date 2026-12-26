// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LocalModelManager",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "LocalModelManager", targets: ["LocalModelManager"])
    ],
    targets: [
        .executableTarget(
            name: "LocalModelManager",
            path: "Sources/LocalModelManager"
        )
    ]
)
