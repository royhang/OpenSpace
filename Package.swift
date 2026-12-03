// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenSpace",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "OpenSpace", targets: ["OpenSpaceApp"]),
        .library(name: "OpenSpaceCore", targets: ["OpenSpaceCore"])
    ],
    targets: [
        .target(
            name: "OpenSpaceCore",
            path: "Sources/OpenSpaceCore"
        ),
        .executableTarget(
            name: "OpenSpaceApp",
            dependencies: ["OpenSpaceCore"],
            path: "Sources/OpenSpaceApp"
        ),
        .testTarget(
            name: "OpenSpaceCoreTests",
            dependencies: ["OpenSpaceCore"],
            path: "Tests/OpenSpaceCoreTests"
        )
    ]
)
