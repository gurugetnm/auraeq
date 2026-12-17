import Foundation
import CoreAudio
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

// A headless harness for the things that can only be answered by running on real
// hardware: what devices exist, whether a process tap actually delivers audio on
// this Mac, and what the DSP costs.
//
// Everything it prints is a measurement. Where a number cannot be obtained it says
// so rather than reporting a plausible one.

func heading(_ text: String) {
    print("\n\u{001B}[1m\(text)\u{001B}[0m")
    print(String(repeating: "-", count: text.count))
}

func cpuTimeSeconds() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
    let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    return user + system
}

func residentBytes() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.resident_size : 0
}

if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "limiter-study" {
    runLimiterStudy(arguments: Array(CommandLine.arguments.dropFirst(2)))
    exit(0)
}

// MARK: - Environment

heading("Environment")
print("macOS supports process taps: \(AudioEngine.isSupportedSystem ? "yes" : "no (needs 14.2+)")")
let version = ProcessInfo.processInfo.operatingSystemVersion
print("macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")

// MARK: - Devices

heading("Output devices")
let devices = SystemAudioDevices.outputDevices()
if devices.isEmpty {
    print("none found")
} else {
    for device in devices {
        let model = HeadphoneMatcher.modelKey(forDeviceNamed: device.name)
        print(String(
            format: "  %-34s %-11s %7.0f Hz  %d ch%@",
            (device.name as NSString).utf8String!,
            (device.transport.displayName as NSString).utf8String!,
            device.nominalSampleRate,
            device.outputChannelCount,
            (model.map { "  [recognised: \($0)]" } ?? "") as NSString as String
        ))
    }
}
if let current = SystemAudioDevices.defaultOutputDescriptor() {
    print("\ncurrent default output: \(current.name) (\(current.transport.displayName))")
    if let key = HeadphoneMatcher.modelKey(forDeviceNamed: current.name) {
        print("recognised model: \(HeadphoneMatcher.modelName(forModelKey: key) ?? key)")
    } else {
        print("recognised model: none")
    }
} else {
    print("\nno default output device")
}

// MARK: - DSP cost

heading("DSP cost (measured)")

func benchmark(label: String, configuration: EQConfiguration, sampleRate: Double, blockSize: Int,
               amplitude: Double = 0.25) {
    let kernel = RealtimeEQKernel()
    kernel.prepare(sampleRate: sampleRate, channelCount: 2)
    kernel.setConfiguration(configuration)
    kernel.settle()

    var buffers: [[Float]] = (0..<2).map { _ in
        (0..<blockSize).map { Float(amplitude * sin(2.0 * Double.pi * 440 * Double($0) / sampleRate)) }
    }
    // Warm up, so the first-touch page faults are not in the measurement.
    for _ in 0..<50 { kernel.process(buffers: &buffers) }

    let secondsToRender = 60.0
    let blocks = Int(secondsToRender * sampleRate / Double(blockSize))
    let startCPU = cpuTimeSeconds()
    let startWall = Date()
    for _ in 0..<blocks { kernel.process(buffers: &buffers) }
    let cpuUsed = cpuTimeSeconds() - startCPU
    let wallUsed = Date().timeIntervalSince(startWall)

    let audioSeconds = Double(blocks * blockSize) / sampleRate
    // The share of one core the render callback would use in real time.
    let coreShare = cpuUsed / audioSeconds * 100.0
    print(String(
        format: "  %-28s %6.0f Hz  %4d frames   %5.3f%% of one core   (%.2f s CPU for %.0f s audio, %.2f s wall)",
        (label as NSString).utf8String!, sampleRate, blockSize, coreShare, cpuUsed, audioSeconds, wallUsed
    ))
}

let flat = EQConfiguration(manualPreampDB: 0, preampMode: .manual)
let tenBand = EQConfiguration(
    graphicGainsDB: [5, 4, 2, -1.5, -1, 0, 1.5, 1, 2, 1], preampMode: .automatic)
let correction = EQConfiguration(
    parametricFilters: BuiltInCorrections.sonyWH1000XM5.filters, preampMode: .automatic)
let worstCase = EQConfiguration(
    graphicGainsDB: [5, 4, 2, -1.5, -1, 0, 1.5, 1, 2, 1],
    parametricFilters: BuiltInCorrections.sonyWH1000XM5.filters,
    preampMode: .automatic)

// The limiter only does work when a boost pushes a peak over its threshold, so
// one case drives it with a near-full-scale signal through a volume-matched
// boost: the worst the audio thread can see.
let limiting = EQConfiguration(
    graphicGainsDB: [6, 6, 6, 6, 6, 6, 6, 6, 6, 6],
    parametricFilters: BuiltInCorrections.sonyWH1000XM5.filters,
    preampMode: .volumeMatched)

for rate in [44_100.0, 48_000.0, 96_000.0] {
    for blockSize in [512, 1_024] {
        benchmark(label: "20 sections, limiting", configuration: limiting,
                  sampleRate: rate, blockSize: blockSize, amplitude: 0.95)
        benchmark(label: "bypass (flat)", configuration: flat, sampleRate: rate, blockSize: blockSize)
        benchmark(label: "10-band graphic", configuration: tenBand, sampleRate: rate, blockSize: blockSize)
        benchmark(label: "XM5 correction (10 PEQ)", configuration: correction, sampleRate: rate, blockSize: blockSize)
        benchmark(label: "both (20 sections)", configuration: worstCase, sampleRate: rate, blockSize: blockSize)
    }
}

print(String(format: "\nresident memory after DSP benchmarks: %.1f MB",
             Double(residentBytes()) / 1_048_576.0))

// MARK: - Live capture check

heading("Live capture check")

guard CommandLine.arguments.contains("--capture") else {
    print("skipped. Pass --capture to create a real process tap and test whether")
    print("audio actually arrives. Play something audible first.")
    print("\nNote: a command-line tool's capture permission is attributed to the")
    print("terminal that launched it, not to AuraEQ, so a result here does not")
    print("predict what the signed app will do.")
    exit(0)
}

print("creating an UNMUTED tap on the default output device.")
print("your audio keeps playing normally throughout this check.\n")

let engine = AudioEngine(captureConfirmed: false)
let finished = DispatchSemaphore(value: 0)
var captureResult: AudioEngine.CaptureCheck?

engine.verifyCapture(timeout: 10) { result in
    captureResult = result
    finished.signal()
}

print("listening for up to 10 seconds...")
_ = finished.wait(timeout: .now() + 25)

switch captureResult {
case .audioCaptured:
    print("\nRESULT: audio arrived through the tap. System audio capture works here.")
case .workingButNothingPlaying:
    print("\nRESULT: the render callback ran, so capture works, but every block was")
    print("silent. Nothing audible was playing. This is not a permission problem.")
case .blockedByPermission:
    print("\nRESULT: the render callback never ran.")
    print("")
    print("Every Core Audio object was created successfully and AudioDeviceStart")
    print("returned no error, but macOS never scheduled a single IO cycle. That is")
    print("what a missing System Audio Recording permission looks like: it is not an")
    print("error and not silence, it is the absence of IO.")
    print("")
    print("A command-line tool cannot fix this. The permission is granted to a signed")
    print("application bundle carrying NSAudioCaptureUsageDescription, and macOS")
    print("attributes a CLI's request to the terminal that launched it.")
case .couldNotStart(let failure):
    print("\nRESULT: the engine could not start.")
    print("reason: \(failure.localizedDescription)")
case nil:
    print("\nRESULT: the check did not complete within its timeout.")
}

let diagnosticsDone = DispatchSemaphore(value: 0)
engine.diagnostics { diagnostics in
    print("\ndiagnostics:")
    print("  state                    \(diagnostics.state)")
    print("  device                   \(diagnostics.outputDeviceName ?? "none")")
    print("  tap sample rate          \(diagnostics.tapSampleRate.map { "\($0) Hz" } ?? "unknown")")
    print("  tap channels             \(diagnostics.tapChannelCount.map(String.init) ?? "unknown")")
    print("  aggregate buffer frames  \(diagnostics.aggregateBufferFrames.map(String.init) ?? "unknown")")
    print("  reported latency         " + (diagnostics.reportedLatencyMilliseconds
        .map { String(format: "%.2f ms (%u frames)", $0, diagnostics.reportedLatencyFrames ?? 0) }
        ?? "unknown"))
    print("  frames rendered          \(diagnostics.renderedFrames)")
    print("  blocks dropped           \(diagnostics.droppedBlocks)")
    print("  non-silent audio seen    \(diagnostics.hasReceivedAudio)")
    diagnosticsDone.signal()
}
_ = diagnosticsDone.wait(timeout: .now() + 5)
