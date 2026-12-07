// swift-tools-version:5.9
import PackageDescription

// The platform-independent heart of KTube: the YouTube (InnerTube) client and
// its parsers, the stream picker, SponsorBlock, captions, storyboards and
// formatting. The app target compiles these same sources directly; this
// package exists so they can be tested with `swift test`, on a Mac or on
// Linux, without a simulator.
let package = Package(
    name: "KTubeCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "KTubeCore", targets: ["KTubeCore"]),
    ],
    targets: [
        .target(name: "KTubeCore"),
        .testTarget(name: "KTubeCoreTests", dependencies: ["KTubeCore"]),
    ]
)
