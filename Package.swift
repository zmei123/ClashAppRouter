// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClashAppRouter",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "ClashAppRouterCore",
            targets: ["ClashAppRouterCore"]
        ),
        .executable(
            name: "ClashAppRouter",
            targets: ["ClashAppRouter"]
        )
    ],
    targets: [
        .target(
            name: "ClashAppRouterCore",
            path: "Sources/ClashAppRouterCore"
        ),
        .executableTarget(
            name: "ClashAppRouter",
            dependencies: ["ClashAppRouterCore"],
            path: "Sources/ClashAppRouter"
        ),
        .testTarget(
            name: "ClashAppRouterCoreTests",
            dependencies: ["ClashAppRouterCore"],
            path: "Tests/ClashAppRouterCoreTests"
        )
    ]
)
