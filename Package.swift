// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Imbellis",
    platforms: [
        .iOS("17.0"),
        .macOS(.v14),
    ],
    products: [
        // Main app product (selected by xtool.yml `product`/default).
        .library(name: "Imbellis", targets: ["ImbellisApp"]),
        // Share Extension product (selected by xtool.yml `extensions`).
        .library(name: "ImbellisShare", targets: ["ImbellisShare"]),
    ],
    targets: [
        // Device-only slice of BeeWare Python-Apple-support (CPython 3.13).
        .binaryTarget(name: "Python", path: "Vendor/Python.xcframework"),
        // Device-only slice of the in-process FFmpeg CLI library (SwiftFFmpeg-iOS 1.2.0).
        .binaryTarget(name: "FFmpeg", path: "Vendor/FFmpeg.xcframework"),
        // C bridge that boots CPython in-process and exposes imbellis_host to Swift.
        // It also hosts yt-dlp's FFmpeg/ffprobe calls via the linked FFmpeg library.
        .target(
            name: "CImbellisPython",
            dependencies: ["Python", "FFmpeg"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("../../Vendor/PythonHeaders"),
                .headerSearchPath("../../Vendor/FFmpegHeaders"),
            ],
            linkerSettings: [
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("VideoToolbox"),
                .linkedLibrary("z"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
                .linkedLibrary("xml2"),
            ]
        ),
        // Pure Foundation models, format planning, settings and version logic.
        .target(name: "ImbellisCore"),
        // Native SwiftUI app + Python engine + AVFoundation muxer.
        .target(
            name: "ImbellisApp",
            dependencies: ["ImbellisCore", "CImbellisPython"]
        ),
        // Share Extension: receives a link from the system share sheet and opens
        // Imbellis through the imbellis://download URL scheme. The principal class is
        // loaded by name from Info.plist, so force the linker to retain it.
        .target(
            name: "ImbellisShare",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-u",
                    "-Xlinker", "_OBJC_CLASS_$_ShareViewController",
                ]),
            ]
        ),
        .testTarget(name: "ImbellisCoreTests", dependencies: ["ImbellisCore"]),
    ],
    swiftLanguageModes: [.v5]
)
