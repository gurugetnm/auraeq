import Foundation
import AppKit
import Darwin
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

/// Opt-in instrumentation for verifying the live engine from outside the app.
///
/// Off unless `defaults write com.gurugetnm.auraeq AuraEQDebugDiagnostics -bool true`
/// was set before launch. When on, it:
///
/// * appends one JSON line a second to `~/Library/Logs/AuraEQ/diagnostics.jsonl`
///   with the engine's counters, levels, and this process's own CPU time and
///   memory footprint, so reliability and long-session tests have a record that
///   does not depend on reading the window;
/// * listens for a few distributed notifications (`com.gurugetnm.auraeq.debug.*`)
///   that select a preset, toggle the master switch, restart the engine, or
///   capture the live callback's input and output to disk for offline analysis.
///
/// Every command is ignored when the default is off, so a release build exposes
/// nothing to other processes. Nothing here runs on the audio thread.
@MainActor
final class DebugDiagnostics {

    static let defaultsKey = "AuraEQDebugDiagnostics"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    private weak var model: AppModel?
    private let engine: AudioEngine
    private var timer: Timer?
    private let directory: URL
    private var logHandle: FileHandle?
    private var observers: [NSObjectProtocol] = []

    init?(model: AppModel, engine: AudioEngine) {
        guard DebugDiagnostics.isEnabled else { return nil }
        self.model = model
        self.engine = engine
        directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AuraEQ", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let log = directory.appendingPathComponent("diagnostics.jsonl")
        // O_APPEND: two instances overlapping at a relaunch each kept their own
        // offset and overwrote each other's lines. With O_APPEND every write
        // lands at the current end, and a line is one write.
        let descriptor = open(log.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        if descriptor >= 0 {
            logHandle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
        write(["event": "launch", "pid": Int(getpid())])

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.record() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        installCommands()
    }

    // MARK: Periodic record

    private func record() {
        engine.diagnostics { [weak self] diagnostics in
            Task { @MainActor in self?.writeRecord(diagnostics) }
        }
    }

    private var lastLatencyFrames = 0

    private func writeRecord(_ d: AudioEngine.Diagnostics) {
        lastLatencyFrames = d.kernelLatencyFrames
        let levels = engine.currentLevels()
        var record: [String: Any] = [
            "event": "tick",
            "state": "\(d.state)",
            "device": d.outputDeviceName ?? NSNull(),
            "rate": d.tapSampleRate ?? NSNull(),
            "channels": d.tapChannelCount ?? NSNull(),
            "bufferFrames": d.aggregateBufferFrames.map { Int($0) } ?? NSNull(),
            "reportedLatencyMs": d.reportedLatencyMilliseconds ?? NSNull(),
            "renderedFrames": d.renderedFrames,
            "droppedBlocks": d.droppedBlocks,
            "clipEvents": d.clipEvents,
            "limitedBlocks": d.limitedBlocks,
            "limiterGainReductionDB": engine.currentLimiterGainReductionDB(),
            "kernelLatencyFrames": d.kernelLatencyFrames,
            "activity": d.activity.rawValue,
            "suspendCount": d.suspendCount,
            "resumeCount": d.resumeCount,
            "silenceGuardCount": d.silenceGuardCount,
            "isGuardingSilence": d.isGuardingSilence,
            "lastMuteSwitchError": d.lastMuteSwitchError ?? "",
            "hasReceivedAudio": d.hasReceivedAudio,
            "excludedProcesses": d.excludedProcessCount ?? NSNull(),
            "tapIsMuting": d.tapIsMuting ?? NSNull(),
            "firstIOLatency": d.firstIOLatency ?? NSNull(),
            "inPeakDB": levels.input.peakDB,
            "outPeakDB": levels.output.peakDB,
            "inRmsDB": levels.input.rmsDB,
            "outRmsDB": levels.output.rmsDB,
        ]
        if let model {
            record["preset"] = model.selectedPreset.name
            record["eqEnabled"] = model.settings.eqEnabled
        }
        record["appVisible"] = NSApp.occlusionState.contains(.visible)
        record.merge(DebugDiagnostics.processUsage()) { $1 }
        write(record)
    }

    /// This process's CPU time and memory footprint, read from the kernel.
    static func processUsage() -> [String: Any] {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        var result: [String: Any] = ["cpuSeconds": cpu]
        if status == KERN_SUCCESS {
            result["footprintMB"] = Double(info.phys_footprint) / 1_048_576
        }
        return result
    }

    /// Record a lifecycle event, timestamped with system uptime.
    func note(_ event: String, _ value: String) {
        write(["event": event, "value": value])
    }

    private func write(_ object: [String: Any]) {
        var object = object
        object["t"] = ISO8601DateFormatter().string(from: Date())
        object["uptime"] = ProcessInfo.processInfo.systemUptime
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.sortedKeys]) else { return }
        logHandle?.write(data + Data([0x0A]))
    }

    // MARK: Commands

    private func installCommands() {
        let center = DistributedNotificationCenter.default()
        func on(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) {
            observers.append(center.addObserver(
                forName: Notification.Name("com.gurugetnm.auraeq.debug." + name),
                object: nil, queue: .main
            ) { note in
                let argument = note.object as? String
                MainActor.assumeIsolated { handler(argument) }
            })
        }
        // object: preset name, case-insensitive.
        on("preset") { [weak self] name in
            guard let self, let model = self.model, let name else { return }
            guard let preset = model.library.allPresets.first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) else {
                self.write(["event": "command-error", "command": "preset", "argument": name])
                return
            }
            model.select(presetID: preset.id)
            self.write(["event": "command", "command": "preset", "argument": preset.name])
        }
        // object: "on" or "off".
        on("eq") { [weak self] value in
            guard let self, let model = self.model else { return }
            model.setEQEnabled(value != "off")
            self.write(["event": "command", "command": "eq", "argument": value ?? "on"])
        }
        on("restart") { [weak self] _ in
            self?.engine.restart()
            self?.write(["event": "command", "command": "restart"])
        }
        // Interface commands, for screenshots and UI checks. They only change
        // what is displayed; none of them touches audio or the capture gate.
        // object: equalizer | presets | devices | settings[:tab]
        on("page") { [weak self] value in
            let parts = (value ?? "equalizer").split(separator: ":").map(String.init)
            let navigation = NavigationModel.shared
            if let page = NavigationModel.Page(rawValue: parts[0]) { navigation.page = page }
            if parts.count > 1, let tab = SettingsTab(rawValue: parts[1]) { navigation.settingsTab = tab }
            self?.write(["event": "command", "command": "page", "argument": value ?? ""])
        }
        // object: graphic | parametric
        on("editor") { value in
            if let mode = NavigationModel.EditorMode(rawValue: value ?? "") {
                NavigationModel.shared.editorMode = mode
            }
        }
        on("inspector") { value in NavigationModel.shared.showInspector = value != "off" }
        // object: system | light | dark. Changes the saved appearance, as the
        // Appearance setting does.
        on("appearance") { [weak self] value in
            guard let model = self?.model, let appearance = AppearancePreference(rawValue: value ?? "") else { return }
            model.setAppearance(appearance)
        }
        // object: permission | verifying | blocked | nodevice | failed | off.
        // Display only: the real capture gate is unchanged.
        on("screen") { [weak self] value in
            guard let model = self?.model else { return }
            switch value {
            case "permission": model.previewStatusOverride = .needsPermission
            case "verifying": model.previewStatusOverride = .verifyingCapture
            case "blocked": model.previewStatusOverride = .captureBlocked
            case "nodevice": model.previewStatusOverride = .noOutputDevice
            case "failed": model.previewStatusOverride = .failed("The output device stopped responding (preview).")
            default: model.previewStatusOverride = nil
            }
        }
        // object: a notice to show, as a device change would.
        on("notice") { [weak self] value in self?.model?.outputNotice = value }

        // object: a label for the capture's file names.
        on("probe") { [weak self] label in
            self?.captureProbe(label: label ?? "probe")
        }
    }

    private func captureProbe(label: String) {
        let safeLabel = label.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let directory = self.directory
        let presetName = model?.selectedPreset.name ?? ""
        let eqEnabled = model?.settings.eqEnabled ?? false
        let configuration = model?.composedConfiguration
        engine.captureProbe { [weak self] capture in
            Task { @MainActor in
                guard let self else { return }
                guard let capture else {
                    self.write(["event": "probe-failed", "label": safeLabel])
                    return
                }
                let base = directory.appendingPathComponent("probe-\(safeLabel)")
                capture.input.withUnsafeBufferPointer {
                    try? Data(buffer: $0).write(to: base.appendingPathExtension("in.f32"))
                }
                capture.output.withUnsafeBufferPointer {
                    try? Data(buffer: $0).write(to: base.appendingPathExtension("out.f32"))
                }
                // The designed response, so analysis compares against what the
                // engine was asked to do rather than a separately derived curve.
                var designed: [[Double]] = []
                if let configuration {
                    let frequencies = FrequencyResponse.logSpacedFrequencies(
                        from: 20, to: 20_000, count: 200)
                    let curve = FrequencyResponse.curveDB(
                        configuration: configuration, frequencies: frequencies,
                        sampleRate: capture.sampleRate)
                    designed = zip(frequencies, curve).map { [$0, $1] }
                }
                let meta: [String: Any] = [
                    "label": safeLabel, "sampleRate": capture.sampleRate,
                    "frames": capture.input.count, "preset": presetName,
                    "eqEnabled": eqEnabled, "designedDB": designed,
                    "latencyFrames": self.lastLatencyFrames,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: meta) {
                    try? data.write(to: base.appendingPathExtension("json"))
                }
                self.write(["event": "probe", "label": safeLabel, "preset": presetName])
            }
        }
    }
}
