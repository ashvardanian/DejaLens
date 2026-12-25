// swift-tools-version:6.4

/**
 *  @file engines/Package.swift
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief The UForm, USearch and NumKong libraries as one local package for the app.
 *
 *  CMake copies this file into `engines/package/`, beside the Swift sources and the binary it names, so
 *  Xcode can't build the app before the engines are built. One binary holds the C and C++ code of all
 *  three libraries, and each keeps its own Swift module on top.
 */

import PackageDescription

let package = Package(
    name: "Engines",
    platforms: [.iOS(.v26)],
    products: [.library(name: "Engines", targets: ["UForm", "USearch", "NumKong"])],
    targets: [
        .binaryTarget(name: "EnginesC", path: "Engines.xcframework"),
        .target(
            name: "UForm",
            dependencies: ["EnginesC"],
            path: "UForm",
            exclude: ["README.md", "Test.swift"],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .target(name: "NumKong", dependencies: ["EnginesC"], path: "NumKong", exclude: ["README.md"]),
        .target(
            name: "USearch",
            dependencies: ["EnginesC", "NumKong"],
            path: "USearch",
            exclude: ["README.md", "Test.swift", "ModalitiesTest.swift"]
        ),
    ]
)
