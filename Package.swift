// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BarScale",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "BarScaleCore",
            targets: ["BarScaleCore"]
        ),
        .executable(
            name: "BarScale",
            targets: ["BarScale"]
        )
    ],
    targets: [
        .target(
            name: "BarScaleCore",
            path: "Sources/BarScaleCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "BarScale",
            dependencies: ["BarScaleCore"],
            path: "Sources/BarScale"
        ),
        .testTarget(
            name: "BarScaleTests",
            dependencies: ["BarScaleCore"],
            path: "Tests/BarScaleTests"
        )
    ]
)
