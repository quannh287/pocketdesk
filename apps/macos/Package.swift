// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusDesk",
    platforms: [.macOS("26.0"), .iOS("18.0")],
    targets: [
        .executableTarget(name: "FocusDesk", resources: [.copy("Resources")]),
        .testTarget(name: "FocusDeskTests", dependencies: ["FocusDesk"]),
    ]
)
