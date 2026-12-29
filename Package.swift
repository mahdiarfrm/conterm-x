// swift-tools-version:6.0
import PackageDescription

// Linux gets the server and its client only. There the headless terminal is a
// plain archive, found through the -L that scripts/build-linux.sh passes.
#if os(Linux)
let terminal: [Target.Dependency] = []
let serverLibraries: [LinkerSetting] = [.linkedLibrary("ghostty-vt")]
let appTargets: [Target] = []
let isBlood = false
#else
// CONTERM_ENGINE=blood makes everything with the terminal of the Blood project,
// from scripts/build-blood.sh, in place of Ghostty's: the server's, and the one
// that draws the windows.
let isBlood = Context.environment["CONTERM_ENGINE"] == "blood"
let terminal: [Target.Dependency] = ["GhosttyVTLib"]
let serverLibraries: [LinkerSetting] = isBlood ? [] : [.linkedLibrary("c++")]
// The headless terminal, built by scripts/build-vt.sh from the same commit as
// GhosttyKit, is never linked into the app: both archives carry the engine's
// internals and would collide. Blood's two are apart in the same way.
let engine: [Target] = isBlood ? [
    .binaryTarget(name: "BloodVTLib", path: "BloodVTLib.xcframework"),
    .binaryTarget(name: "BloodPaneLib", path: "BloodPaneLib.xcframework"),
    .target(name: "CBloodPane", dependencies: ["BloodPaneLib"], path: "Sources/CBloodPane"),
] : [
    .binaryTarget(name: "GhosttyVTLib", path: "GhosttyVTLib.xcframework"),
    .binaryTarget(name: "GhosttyKit", path: "GhosttyKit.xcframework"),
]
let appTargets: [Target] = [
    .executableTarget(
        name: "ContermX",
        dependencies: ["CatchNSException", "CxCore", "CxNvim", "Sparkle"] + (isBlood ? ["CBloodPane", "CxSys"] : ["GhosttyKit"]),
        path: "Sources/ContermX",
        exclude: [isBlood ? "Ghostty" : "Blood"],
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
        ] + (isBlood ? [.linkedFramework("CoreVideo"), .linkedFramework("ImageIO"), .linkedFramework("IOSurface"), .linkedFramework("UniformTypeIdentifiers")] : [])
    ),
    .target(
        name: "CatchNSException",
        path: "Sources/CatchNSException"
    ),
    // Sparkle 2.11.1, pinned by its checksum. scripts/build.sh puts it into
    // the app, and scripts/release.sh signs updates with the tools beside it.
    .binaryTarget(
        name: "Sparkle",
        url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
        checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
    ),
    .testTarget(
        name: "ContermXTests",
        dependencies: isBlood ? ["ContermX"] : ["ContermX", "GhosttyKit"],
        path: "Tests/ContermXTests",
        exclude: [isBlood ? "Ghostty" : "Blood"]
    ),
] + engine
#endif

let package = Package(
    name: "ContermX",
    platforms: [
        .macOS(.v14),
    ],
    targets: appTargets + [
        isBlood
            ? .target(name: "CBlood", dependencies: ["BloodVTLib"], path: "Sources/CBlood")
            : .target(name: "GhosttyVT", dependencies: terminal, path: "Sources/GhosttyVT"),
        .target(
            name: "CxSys",
            path: "Sources/CxSys"
        ),
        .target(
            name: "CxCore",
            dependencies: ["CxSys"],
            path: "Sources/CxCore"
        ),
        // Neovim's language for who draws it, and a model of its screen.
        .target(
            name: "CxNvim",
            path: "Sources/CxNvim"
        ),
        // Lua 5.4.8 as lua.org ships it, without its two programs.
        .target(
            name: "CLua",
            path: "Sources/CLua",
            cSettings: [.define("LUA_USE_POSIX")]
        ),
        // Keeps a pane's shell while the server is replaced. In C, and small:
        // there is one for each pane, and none is ever updated.
        .executableTarget(
            name: "cx-hold",
            dependencies: ["CxSys"],
            path: "Sources/cx-hold"
        ),
        .executableTarget(
            name: "cxd",
            dependencies: ["CxCore", "CxSys", isBlood ? "CBlood" : "GhosttyVT"],
            path: "Sources/cxd",
            exclude: [isBlood ? "Screen.swift" : "ScreenBlood.swift"],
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
        .testTarget(
            name: "CxNvimTests",
            dependencies: ["CxNvim"],
            path: "Tests/CxNvimTests"
        ),
    ]
)
