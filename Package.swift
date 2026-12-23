// swift-tools-version:6.0
import PackageDescription

// Linux gets the server and its client only. There the headless terminal is a
// plain archive, found through the -L that scripts/build-linux.sh passes.
#if os(Linux)
let terminal: [Target.Dependency] = []
let serverLibraries: [LinkerSetting] = [.linkedLibrary("ghostty-vt")]
let appTargets: [Target] = []
#else
let terminal: [Target.Dependency] = ["GhosttyVTLib"]
let serverLibraries: [LinkerSetting] = [.linkedLibrary("c++")]
let appTargets: [Target] = [
    .executableTarget(
        name: "ContermX",
        dependencies: ["GhosttyKit", "CatchNSException", "CxCore"],
        path: "Sources/ContermX",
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
    .testTarget(
        name: "ContermXTests",
        dependencies: ["ContermX", "GhosttyKit"],
        path: "Tests/ContermXTests"
    ),
]
#endif

let package = Package(
    name: "ContermX",
    platforms: [
        .macOS(.v14),
    ],
    targets: appTargets + [
        .target(
            name: "GhosttyVT",
            dependencies: terminal,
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
        // Lua 5.4.8 as lua.org ships it, without its two programs.
        .target(
            name: "CLua",
            path: "Sources/CLua",
            cSettings: [.define("LUA_USE_POSIX")]
        ),
        .executableTarget(
            name: "cxd",
            dependencies: ["CxCore", "CxSys", "GhosttyVT"],
            path: "Sources/cxd",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: serverLibraries
        ),
        .executableTarget(
            name: "cx",
            dependencies: ["CxCore", "CxSys", "CLua"],
            path: "Sources/cx",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "CxTests",
            // It runs cx and cxd but must not link them: some toolchains put
            // every test in one binary, where cxd's terminal and the app's
            // would collide.
            dependencies: ["CxCore", "CxSys"],
            path: "Tests/CxTests",
            exclude: ["Fixtures"]
        ),
    ]
)
