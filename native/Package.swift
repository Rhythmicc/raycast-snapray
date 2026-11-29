// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SnapRay",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SnapRayCore",
            targets: ["SnapRayCore"]
        ),
        .executable(
            name: "SnapRayHelper",
            targets: ["SnapRayHelper"]
        ),
    ],
    targets: [
        .target(
            name: "SnapRayCore",
            path: "Sources/SnapRayCore"
        ),
        .executableTarget(
            name: "SnapRayHelper",
            dependencies: ["SnapRayCore"],
            path: "Sources/SnapRayHelper"
        ),
        .testTarget(
            name: "SnapRayHelperTests",
            dependencies: ["SnapRayCore"],
            path: "Tests/SnapRayHelperTests"
        ),
    ]
)
