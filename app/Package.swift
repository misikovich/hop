// swift-tools-version: 6.0
// Freefall macOS client. Builds with Command Line Tools only (no Xcode):
//   swift build && swift test
import Foundation
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
// `make app-wake` prepares a pinned, static SDK. Ordinary builds and tests
// remain offline and have no dependency on the keyword spotter.
let withWake = ProcessInfo.processInfo.environment["FREEFALL_WAKE"] == "1"
let wakeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(".build/wake").path
let wakeSettings: [SwiftSetting] = withWake ? [.define("FREEFALL_WAKE"), .unsafeFlags(["-I", wakeDir + "/include"])] : []
let wakeLink: [LinkerSetting] = withWake ? [
    .unsafeFlags(["-L", wakeDir + "/lib"]),
    .linkedLibrary("sherpa-onnx-c-api"), .linkedLibrary("sherpa-onnx-core"),
    .linkedLibrary("kaldi-native-fbank-core"), .linkedLibrary("kissfft-float"),
    .linkedLibrary("sherpa-onnx-kaldifst-core"), .linkedLibrary("sherpa-onnx-fst"),
    .linkedLibrary("kaldi-decoder-core"), .linkedLibrary("kaldi-hmm-gmm-core"), .linkedLibrary("kaldi-native-io-core"),
    .linkedLibrary("sherpa-onnx-fstfar"), .linkedLibrary("sherpa-onnx-fstlookahead"), .linkedLibrary("sherpa-onnx-fstngram"),
    .linkedLibrary("utf8proc"), .linkedLibrary("ssentencepiece_core"), .linkedLibrary("onnxruntime"), .linkedLibrary("c++"),
    .linkedFramework("Accelerate"), .linkedFramework("CoreML"),
] : []

// With Command Line Tools only, swift-testing's Testing.framework lives outside
// the default search path. Add it only when xcode-select points at Command Line
// Tools and the framework is present (no-op under full Xcode).
let cltFrameworks = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
func selectedDeveloperDir() -> String? {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    task.arguments = ["-p"]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do {
        try task.run()
    } catch {
        return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0, let path = String(data: data, encoding: .utf8) else { return nil }
    return URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath().path
}
let cltDeveloperDir = URL(fileURLWithPath: "/Library/Developer/CommandLineTools").resolvingSymlinksInPath().path
let hasCLTTesting = selectedDeveloperDir() == cltDeveloperDir
    && FileManager.default.fileExists(atPath: cltFrameworks + "/Testing.framework")
// The CLT copy of _Testing_Foundation ships without a module, so the
// Testing+Foundation cross-import overlay is turned off.
let testSwift: [SwiftSetting] = v5 + (hasCLTTesting
    ? [.unsafeFlags(["-F", cltFrameworks, "-Xfrontend", "-disable-cross-import-overlays"])] : [])
let testLink: [LinkerSetting] = hasCLTTesting ? [.unsafeFlags(["-F", cltFrameworks, "-Xlinker", "-rpath", "-Xlinker", cltFrameworks])] : []

let package = Package(
    name: "Freefall",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FreefallCore", targets: ["FreefallCore"]),
        .library(name: "FreefallClient", targets: ["FreefallClient"]),
        .executable(name: "FreefallApp", targets: ["FreefallApp"]),
        .executable(name: "freefall-client", targets: ["freefall-client"]),
        .executable(name: "FixtureApp", targets: ["FixtureApp"]),
    ],
    targets: [
        // Pure Foundation: protocol, parser, mapping, event planning, kill switch.
        .target(name: "FreefallCore", swiftSettings: v5),
        // macOS frameworks: capture, audio, executor, input tap, overlay, session.
        .target(
            name: "FreefallClient",
            dependencies: ["FreefallCore"],
            swiftSettings: v5,
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "FreefallApp",
            dependencies: ["FreefallCore", "FreefallClient"],
            swiftSettings: v5 + wakeSettings,
            linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("Security")] + wakeLink
        ),
        .executableTarget(name: "freefall-client", dependencies: ["FreefallCore", "FreefallClient"], swiftSettings: v5),
        .executableTarget(name: "FixtureApp", swiftSettings: v5),
        .testTarget(name: "FreefallAppTests", dependencies: ["FreefallApp"], swiftSettings: testSwift + wakeSettings, linkerSettings: testLink + wakeLink),
        .testTarget(name: "FreefallCoreTests", dependencies: ["FreefallCore"], swiftSettings: testSwift, linkerSettings: testLink),
        .testTarget(
            name: "FreefallClientTests", dependencies: ["FreefallCore", "FreefallClient"],
            swiftSettings: testSwift, linkerSettings: testLink),
    ]
)
