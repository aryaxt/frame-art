// swift-tools-version: 6.0
// FrameKit: talks to Samsung Frame TVs on the local network (discovery, pairing, Art Mode).
// A Swift port of frameart/tv.py, used by the iOS app and testable from a Mac with `swift run framekit`.
import PackageDescription

let package = Package(
    name: "FrameKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "FrameKit", targets: ["FrameKit"]),
        .executable(name: "framekit", targets: ["FrameKitCLI"]),
    ],
    targets: [
        .target(name: "FrameKit"),
        .executableTarget(name: "FrameKitCLI", dependencies: ["FrameKit"]),
        .testTarget(name: "FrameKitTests", dependencies: ["FrameKit"]),
    ]
)
