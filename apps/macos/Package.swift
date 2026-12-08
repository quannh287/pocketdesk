// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusDesk",
    platforms: [.macOS("26.0"), .iOS("18.0")],
    targets: [
        // C header and module map of the Rust host core; built by scripts/macos-core.sh.
        .systemLibrary(name: "CPocketHost", path: "Sources/CPocketHost"),
        // UniFFI output is not Swift 6 clean, so it lives in its own Swift 5 target.
        .target(
            name: "PocketHostFFI",
            dependencies: ["CPocketHost"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-L../../core/target/release", "-lpocketdesk_host_ffi"])]
        ),
        .executableTarget(
            name: "FocusDesk",
            dependencies: [.target(name: "PocketHostFFI", condition: .when(platforms: [.macOS]))],
            exclude: ["Localizable.xcstrings"],
            resources: [.copy("Resources")]
        ),
        .testTarget(name: "FocusDeskTests", dependencies: ["FocusDesk"]),
    ]
)
