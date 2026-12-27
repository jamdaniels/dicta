// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Dicta",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Dicta", targets: ["Dicta"])
    ],
    dependencies: [
        // Without traits, FluidAudio leaves out text-to-speech, whose word lists
        // are partly GPL, speaker detection and text normalization.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.8", traits: []),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "6.29.3")
    ],
    targets: [
        .executableTarget(
            name: "Dicta",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "GRDB", package: "GRDB.swift")
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "DictaTests",
            dependencies: ["Dicta"]
        )
    ],
    swiftLanguageModes: [.v5]
)
