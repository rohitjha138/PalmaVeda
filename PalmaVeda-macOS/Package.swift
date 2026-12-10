// swift-tools-version: 5.10
// Lets the Mac host build with only the Command Line Tools: `swift build` or scripts/build-mac.sh.
import PackageDescription

let package = Package(
    name: "PalmaVedaHost",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../SharedKit")],
    targets: [.executableTarget(name: "PalmaVedaHost", dependencies: ["SharedKit"], path: "Sources/PalmaVedaHost")]
)
