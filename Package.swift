// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hoardless",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Hoardless",
            path: "Sources/Hoardless"
        ),
        .testTarget(
            name: "HoardlessTests",
            dependencies: ["Hoardless"],
            path: "Tests/HoardlessTests"
        ),
    ]
)
