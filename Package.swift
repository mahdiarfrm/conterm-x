// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Conterm",
    platforms: [
        .macOS(.v14),
    ],
    targets: [
        .executableTarget(
            name: "Conterm",
            dependencies: ["GhosttyKit", "CatchNSException", "CxCore"],
            path: "Sources/Conterm",
            resources: [
                .process("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("IOKit"),
                .linkedLibrary("c++"),
            ]
        ),
        .target(
            name: "CatchNSException",
            path: "Sources/CatchNSException"
        ),
        .binaryTarget(
            name: "GhosttyKit",
            path: "GhosttyKit.xcframework"
        ),
        // The headless terminal, built by scripts/build-vt.sh from the same
        // Ghostty commit. Never linked into the app: both archives carry
        // Ghostty's internals and would collide.
        .binaryTarget(
            name: "GhosttyVTLib",
            path: "GhosttyVTLib.xcframework"
        ),
        .target(
            name: "GhosttyVT",
            dependencies: ["GhosttyVTLib"],
            path: "Sources/GhosttyVT"
        ),
        .target(
            name: "CxSys",
            path: "Sources/CxSys"
        ),
        .target(
            name: "CxCore",
            dependencies: ["CxSys"],
            path: "Sources/CxCore"
        ),
        .executableTarget(
            name: "cxd",
            dependencies: ["CxCore", "CxSys", "GhosttyVT"],
            path: "Sources/cxd",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .executableTarget(
            name: "cx",
            dependencies: ["CxCore", "CxSys"],
            path: "Sources/cx",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "CxTests",
            // It runs cx and cxd but must not link them: some toolchains put
            // every test in one binary, where cxd's terminal and the app's
            // would collide.
            dependencies: ["CxCore", "CxSys"],
            path: "Tests/CxTests"
        ),
        .testTarget(
            name: "ContermTests",
            dependencies: ["Conterm", "GhosttyKit"],
            path: "Tests/ContermTests"
        ),
    ]
)
