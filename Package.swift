// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AuraEQ",
    platforms: [.macOS("14.2")],
    products: [
        .executable(name: "AuraEQ", targets: ["AuraEQApp"]),
        .library(name: "AuraEQDSP", targets: ["AuraEQDSP"]),
        .library(name: "AuraEQCore", targets: ["AuraEQCore"]),
        .library(name: "AuraEQAudio", targets: ["AuraEQAudio"]),
        .executable(name: "auraeq-bench", targets: ["AuraEQBench"]),
    ],
    targets: [
        // Pure DSP. No Core Audio, no UI, no I/O. Fully unit-testable and
        // deliberately free of anything that could allocate on the audio thread.
        .target(
            name: "AuraEQDSP",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // Presets, profiles, settings, device identity rules. Still no Core Audio
        // and no UI, so the decision logic can be tested without hardware.
        .target(
            name: "AuraEQCore",
            dependencies: ["AuraEQDSP"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // Core Audio HAL: process taps, aggregate devices, the realtime IOProc.
        // Swift 5 language mode: Core Audio callbacks are C function pointers with
        // raw context pointers, which strict concurrency cannot express usefully.
        .target(
            name: "AuraEQAudio",
            dependencies: ["AuraEQDSP", "AuraEQCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Accelerate"),
            ]
        ),

        // SwiftUI application layer.
        .executableTarget(
            name: "AuraEQApp",
            dependencies: ["AuraEQDSP", "AuraEQCore", "AuraEQAudio"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // Headless benchmark/diagnostic harness. Reports measured numbers only.
        .executableTarget(
            name: "AuraEQBench",
            dependencies: ["AuraEQDSP", "AuraEQCore", "AuraEQAudio"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .testTarget(
            name: "AuraEQDSPTests",
            dependencies: ["AuraEQDSP"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "AuraEQCoreTests",
            dependencies: ["AuraEQCore", "AuraEQDSP"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
