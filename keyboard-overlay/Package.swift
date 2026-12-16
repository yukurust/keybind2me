// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeyOverlay",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "KeyOverlay", targets: ["KeyOverlay"]),
        .executable(name: "KeyOverlayHIDDiagnose", targets: ["KeyOverlayHIDDiagnose"]),
        .library(name: "KeyOverlayCore", targets: ["KeyOverlayCore"])
    ],
    targets: [
        .target(
            name: "KeyOverlayCore",
            path: "Sources/KeyOverlayCore",
            resources: [
                .copy("Resources/Presets"),
                .copy("Resources/Examples"),
                .copy("Resources/Branding")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .executableTarget(
            name: "KeyOverlay",
            dependencies: ["KeyOverlayCore"],
            path: "Sources/KeyOverlay"
        ),
        .executableTarget(
            name: "KeyOverlayHIDDiagnose",
            dependencies: ["KeyOverlayCore"],
            path: "Sources/KeyOverlayHIDDiagnose"
        ),
        .testTarget(
            name: "KeyOverlayTests",
            dependencies: ["KeyOverlayCore"],
            path: "Tests/KeyOverlayTests"
        )
    ]
)
