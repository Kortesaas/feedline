// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Feedline",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FeedlineCore", targets: ["FeedlineCore"]),
        .executable(name: "Feedline", targets: ["Feedline"]),
        .executable(name: "feedline-probe", targets: ["feedline-probe"]),
    ],
    targets: [
        .systemLibrary(name: "CSRT", pkgConfig: "srt", providers: [.brew(["srt"])]),
        .systemLibrary(name: "CX264", pkgConfig: "x264", providers: [.brew(["x264"])]),
        .target(name: "CSystem", linkerSettings: [.linkedFramework("CoreGraphics")]),
        .target(name: "CSyphon", exclude: ["LICENSE.txt"], cSettings: [.headerSearchPath("include/Syphon"), .define("SYPHONLOG(...)", to: "")],
                linkerSettings: [.linkedFramework("Cocoa"), .linkedFramework("IOSurface"), .linkedFramework("Metal")]),
        .target(name: "FeedlineCore", dependencies: ["CSRT", "CX264", "CSystem", "CSyphon"]),
        .target(name: "BridgeSimulator", dependencies: ["FeedlineCore", "CSRT"]),
        .executableTarget(name: "feedline-probe", dependencies: ["FeedlineCore", "BridgeSimulator"]),
        .executableTarget(name: "Feedline", dependencies: ["FeedlineCore"]),
        .testTarget(name: "FeedlineCoreTests", dependencies: ["FeedlineCore", "BridgeSimulator", "CSyphon", "CSystem"]),
        .testTarget(name: "FeedlineTests", dependencies: ["Feedline", "FeedlineCore", "BridgeSimulator"]),
    ]
)
