// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeyLens",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "KeyLens", targets: ["KeyLens"]),
        .executable(name: "KeyLensHIDDiagnose", targets: ["KeyLensHIDDiagnose"]),
        .library(name: "KeyLensCore", targets: ["KeyLensCore"])
    ],
    targets: [
        .target(
            name: "KeyLensCore",
            path: "Sources/KeyLensCore",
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
            name: "KeyLens",
            dependencies: ["KeyLensCore"],
            path: "Sources/KeyLens"
        ),
        .executableTarget(
            name: "KeyLensHIDDiagnose",
            dependencies: ["KeyLensCore"],
            path: "Sources/KeyLensHIDDiagnose"
        ),
        .testTarget(
            name: "KeyLensTests",
            dependencies: ["KeyLensCore"],
            path: "Tests/KeyLensTests"
        )
    ]
)
