// swift-tools-version: 5.9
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
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.12.4"),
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
    ]
)
