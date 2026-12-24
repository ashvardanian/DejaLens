// swift-tools-version:6.4

import PackageDescription

let package = Package(
    name: "Engines",
    platforms: [.iOS(.v26)],
    products: [.library(name: "Engines", targets: ["UForm", "USearch", "NumKong"])],
    targets: [
        .binaryTarget(name: "EnginesC", path: "build/Engines.xcframework"),
        .target(
            name: "UForm",
            dependencies: ["EnginesC"],
            path: "build/UForm",
            exclude: ["README.md", "Test.swift"],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .target(name: "NumKong", dependencies: ["EnginesC"], path: "build/NumKong", exclude: ["README.md"]),
        .target(
            name: "USearch",
            dependencies: ["EnginesC", "NumKong"],
            path: "build/USearch",
            exclude: ["README.md", "Test.swift", "ModalitiesTest.swift"]
        ),
    ]
)
