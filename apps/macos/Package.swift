// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusDesk",
    platforms: [.macOS("26.0"), .iOS("18.0")],
    targets: [
        // C header and module map of the Rust host core; built by scripts/macos-core.sh.
        .systemLibrary(name: "CPocketHost", path: "Sources/CPocketHost"),
        // BoltFFI output is not Swift 6 clean, so it lives in its own Swift 5 target.
        .target(
            name: "PocketHostFFI",
            dependencies: ["CPocketHost"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-L../../core/target/release", "-lpocketdesk_host_ffi"])]
        ),
        // Sounds and window pinning ported from SoundBar; Swift 5 mode like the FFI target.
        .target(name: "SoundKit", resources: [.copy("Resources")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "FocusDesk",
            dependencies: [
                .target(name: "PocketHostFFI", condition: .when(platforms: [.macOS])),
                .target(name: "SoundKit", condition: .when(platforms: [.macOS])),
            ],
            exclude: ["Localizable.xcstrings"],
            resources: [.copy("Resources")]
        ),
        .testTarget(name: "FocusDeskTests", dependencies: ["FocusDesk"]),
        .testTarget(name: "SoundKitTests", dependencies: ["SoundKit"]),
    ]
)
