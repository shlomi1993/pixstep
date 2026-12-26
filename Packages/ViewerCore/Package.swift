// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ViewerCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ViewerCore", targets: ["ViewerCore"]),
        // Makes pictures for tests, so that none are stored in the repository.
        .library(name: "ViewerTestSupport", targets: ["ViewerTestSupport"]),
    ],
    targets: [
        .target(name: "ImageIOGuard", linkerSettings: [.linkedFramework("ImageIO"), .linkedFramework("CoreFoundation")]),
        .target(name: "ViewerCore", dependencies: ["ImageIOGuard"]),
        .target(name: "ViewerTestSupport"),
        .testTarget(name: "ViewerCoreTests", dependencies: ["ViewerCore", "ViewerTestSupport"]),
    ]
)
