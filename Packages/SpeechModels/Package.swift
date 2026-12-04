// swift-tools-version: 6.2
import PackageDescription

/// The speech models the user can download in settings, and the native engines that run them.
/// Kept apart from DaydreamCore, which is pure logic and tested on its own.
let package = Package(
    name: "SpeechModels",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SpeechModels", targets: ["SpeechModels"]),
    ],
    targets: [
        // transcribe.cpp (MIT, github.com/handy-computer/transcribe.cpp): Nemotron streaming.
        // The release's own framework (dynamic, with ggml inside), checked against its SHA-256.
        .binaryTarget(
            name: "CTranscribe",
            url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.5.2/TranscribeCpp.xcframework.zip",
            checksum: "7ce0c29c923bcd7e3b081d2f884e425c14aabc222fb27a530dead28e8e675615"
        ),
        // whisper.cpp (MIT, github.com/ggml-org/whisper.cpp), built by Scripts/build-whisper.sh.
        .binaryTarget(name: "DaydreamWhisper", path: "DaydreamWhisper.xcframework"),
        .target(name: "SpeechModels", dependencies: ["CTranscribe", "DaydreamWhisper"]),
    ]
)
