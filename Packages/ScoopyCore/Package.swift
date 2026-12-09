// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ScoopyCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ScoopyCore", targets: ["ScoopyCore"])
    ],
    targets: [
        .target(name: "ScoopyCore"),
        .testTarget(
            name: "ScoopyCoreTests",
            dependencies: ["ScoopyCore"],
            resources: [.copy("Fixtures")]
        )
    ]
)
