import Foundation
import AuraEQDSP

// Decision logic behind the interface, kept here as plain values so it is tested
// without a window, a device or an audio engine. The app layer only renders what
// these return.

// MARK: - A/B comparison

/// Two preset slots the user can flip between to compare settings by ear.
///
/// The active slot follows whatever preset is selected, so the flow is: listen on
/// A, switch to B, pick another preset, then flip back and forth. Nothing here
/// touches audio; flipping returns a preset to select, and selection goes through
/// the same path as every other preset change (ramped, volume-matched).
public struct ABComparison: Equatable, Sendable {
    public enum Slot: String, Sendable, CaseIterable {
        case a = "A"
        case b = "B"

        public var other: Slot { self == .a ? .b : .a }
    }

    public private(set) var slotA: UUID?
    public private(set) var slotB: UUID?
    public private(set) var active: Slot

    public init(slotA: UUID? = nil, slotB: UUID? = nil, active: Slot = .a) {
        self.slotA = slotA
        self.slotB = slotB
        self.active = active
    }

    public func presetID(in slot: Slot) -> UUID? {
        slot == .a ? slotA : slotB
    }

    /// Both slots hold presets, and they differ: flipping will change the sound.
    public var isComparing: Bool {
        guard let slotA, let slotB else { return false }
        return slotA != slotB
    }

    /// Record that `presetID` is now selected. The active slot follows it.
    public mutating func noteSelection(_ presetID: UUID) {
        set(active, to: presetID)
    }

    /// Make `slot` active and return the preset to select, or nil when nothing
    /// needs to change. An empty slot, or one whose preset no longer exists, takes
    /// the current preset rather than switching to nothing.
    public mutating func activate(
        _ slot: Slot,
        currentPresetID: UUID,
        exists: (UUID) -> Bool
    ) -> UUID? {
        active = slot
        guard let target = presetID(in: slot), exists(target) else {
            set(slot, to: currentPresetID)
            return nil
        }
        return target == currentPresetID ? nil : target
    }

    /// Flip to the other slot.
    public mutating func toggle(currentPresetID: UUID, exists: (UUID) -> Bool) -> UUID? {
        activate(active.other, currentPresetID: currentPresetID, exists: exists)
    }

    private mutating func set(_ slot: Slot, to id: UUID) {
        if slot == .a { slotA = id } else { slotB = id }
    }
}

// MARK: - Graph coordinates

/// The response graph's mapping between frequency/gain and points.
///
/// Logarithmic in frequency from 20 Hz to 20 kHz, linear in decibels around 0.
/// Used for drawing the curve and for turning a drag back into a filter value, so
/// the two can never disagree about where a point is.
public struct ResponseScale: Equatable, Sendable {
    public static let minimumFrequency = 20.0
    public static let maximumFrequency = 20_000.0
    public static let gridFrequencies: [Double] = [20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 20_000]

    public var width: Double
    public var height: Double
    /// Half the visible span in decibels: the graph shows ±`decibelRange`.
    public var decibelRange: Double

    public init(width: Double, height: Double, decibelRange: Double = 15) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        self.decibelRange = max(decibelRange, 1)
    }

    public var gridDecibels: [Double] {
        let step = decibelRange > 12 ? 6.0 : 3.0
        var result: [Double] = []
        var value = -(decibelRange / step).rounded(.down) * step
        while value <= decibelRange + 1e-9 { result.append(value); value += step }
        return result
    }

    private static let logMin = log10(minimumFrequency)
    private static let logSpan = log10(maximumFrequency) - log10(minimumFrequency)

    public func x(forFrequency frequency: Double) -> Double {
        let clamped = min(max(frequency, Self.minimumFrequency), Self.maximumFrequency)
        return (log10(clamped) - Self.logMin) / Self.logSpan * width
    }

    public func frequency(forX x: Double) -> Double {
        let fraction = min(max(x / width, 0), 1)
        return pow(10, Self.logMin + fraction * Self.logSpan)
    }

    public func y(forDecibels decibels: Double) -> Double {
        let clamped = min(max(decibels, -decibelRange), decibelRange)
        return height / 2 - clamped / decibelRange * (height / 2)
    }

    public func decibels(forY y: Double) -> Double {
        let value = (height / 2 - y) / (height / 2) * decibelRange
        return min(max(value, -decibelRange), decibelRange)
    }

    /// "20", "500", "1k", "2.5k".
    public static func frequencyLabel(_ frequency: Double) -> String {
        if frequency >= 1_000 {
            let kilohertz = frequency / 1_000
            return kilohertz == kilohertz.rounded()
                ? "\(Int(kilohertz))k"
                : String(format: "%.1fk", kilohertz)
        }
        return "\(Int(frequency.rounded()))"
    }
}

// MARK: - Value adjustment

/// How band and filter gains move under keyboard and pointer control.
public enum GainAdjustment {
    /// Arrow keys.
    public static let coarseStep = 0.5
    /// Option + arrow keys, and Option-drag precision.
    public static let fineStep = 0.1

    /// A gain moved by `delta`, rounded to 0.1 dB and kept within `range`.
    public static func adjusted(
        _ gain: Double,
        by delta: Double,
        in range: ClosedRange<Double> = GraphicEQBands.gainRange
    ) -> Double {
        clampedAndRounded(gain + delta, in: range)
    }

    public static func clampedAndRounded(
        _ gain: Double,
        in range: ClosedRange<Double> = GraphicEQBands.gainRange
    ) -> Double {
        guard gain.isFinite else { return 0 }
        let rounded = (gain * 10).rounded() / 10
        let clamped = min(max(rounded, range.lowerBound), range.upperBound)
        return clamped == 0 ? 0 : clamped   // never "-0.0"
    }

    /// The gain after a vertical drag of `deltaY` points (down is positive) on a
    /// control `height` points tall that spans `range`. `fine` drags at a tenth
    /// of the speed.
    public static func dragged(
        from startGain: Double,
        deltaY: Double,
        height: Double,
        fine: Bool,
        in range: ClosedRange<Double> = GraphicEQBands.gainRange
    ) -> Double {
        guard height > 0 else { return startGain }
        let perPoint = (range.upperBound - range.lowerBound) / height
        let delta = -deltaY * perPoint * (fine ? 0.1 : 1)
        return clampedAndRounded(startGain + delta, in: range)
    }
}

// MARK: - Engine status

/// The engine's state as the interface sees it, mirrored from the audio layer so
/// the mapping below can be tested without Core Audio.
public enum EngineCondition: Equatable, Sendable {
    case stopped
    case starting
    case running
    case bypassed
    case failed(String)
}

public enum EngineActivityCondition: String, Equatable, Sendable {
    case idle, waitingForAudio, processing, suspending, resuming, recovering
}

/// One answer to "what is AuraEQ doing right now, and can the equaliser be used?"
public struct EngineStatus: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Capture has never been confirmed on this Mac.
        case needsPermission
        /// A capture check is running.
        case verifyingCapture
        /// Audio is playing but no IO reaches AuraEQ: the permission is missing
        /// or was refused.
        case captureBlocked
        case noOutputDevice
        case failed(String)
        case starting
        case stopped
        /// Rebuilding after a device or system change.
        case recovering
        /// Running, output released until something plays.
        case standby
        case equalizing
        case bypassed
    }

    public enum Tone: Equatable, Sendable {
        case active, neutral, warning, error
    }

    public struct Input: Equatable, Sendable {
        public var captureConfirmed: Bool
        public var captureBlocked: Bool
        public var captureCheckInProgress: Bool
        public var hasOutputDevice: Bool
        public var engine: EngineCondition
        public var activity: EngineActivityCondition

        public init(
            captureConfirmed: Bool,
            captureBlocked: Bool = false,
            captureCheckInProgress: Bool = false,
            hasOutputDevice: Bool = true,
            engine: EngineCondition = .running,
            activity: EngineActivityCondition = .processing
        ) {
            self.captureConfirmed = captureConfirmed
            self.captureBlocked = captureBlocked
            self.captureCheckInProgress = captureCheckInProgress
            self.hasOutputDevice = hasOutputDevice
            self.engine = engine
            self.activity = activity
        }
    }

    public var kind: Kind
    /// The equaliser may be shown and edited. False until capture has been
    /// confirmed and while it is blocked: the same gate the engine uses before it
    /// will ever mute the output.
    public var isEqualizerUnlocked: Bool

    public static func resolve(_ input: Input) -> EngineStatus {
        let unlocked = input.captureConfirmed && !input.captureBlocked
        let kind: Kind
        if !input.captureConfirmed {
            kind = input.captureCheckInProgress ? .verifyingCapture : .needsPermission
        } else if input.captureBlocked {
            kind = input.captureCheckInProgress ? .verifyingCapture : .captureBlocked
        } else if !input.hasOutputDevice {
            kind = .noOutputDevice
        } else {
            switch input.engine {
            case .failed(let reason): kind = .failed(reason)
            case .starting: kind = .starting
            case .stopped: kind = .stopped
            case .bypassed, .running:
                switch input.activity {
                case .recovering:
                    kind = .recovering
                case .waitingForAudio, .suspending, .resuming:
                    // Releasing the output when idle, and taking it back, are
                    // routine (multipoint), not a fault to recover from.
                    kind = input.engine == .bypassed ? .bypassed : .standby
                case .idle, .processing:
                    kind = input.engine == .bypassed ? .bypassed : .equalizing
                }
            }
        }
        return EngineStatus(kind: kind, isEqualizerUnlocked: unlocked)
    }

    public var title: String {
        switch kind {
        case .needsPermission: return "Setup required"
        case .verifyingCapture: return "Checking audio"
        case .captureBlocked: return "Permission needed"
        case .noOutputDevice: return "No output device"
        case .failed: return "Engine unavailable"
        case .starting: return "Starting"
        case .stopped: return "Stopped"
        case .recovering: return "Recovering"
        case .standby: return "Ready"
        case .equalizing: return "Equalizing"
        case .bypassed: return "Bypassed"
        }
    }

    public var detail: String {
        switch kind {
        case .needsPermission:
            return "AuraEQ has not confirmed it can read system audio yet."
        case .verifyingCapture:
            return "Listening for audio through an unmuted tap."
        case .captureBlocked:
            return "Audio is playing but none reaches AuraEQ."
        case .noOutputDevice:
            return "macOS reports no audio output."
        case .failed(let reason):
            return reason
        case .starting:
            return "Building the audio tap."
        case .stopped:
            return "The audio engine is not running."
        case .recovering:
            return "Reconnecting to the output device."
        case .standby:
            return "Output released until audio plays."
        case .equalizing:
            return "Processing system audio."
        case .bypassed:
            return "Audio passes through unchanged."
        }
    }

    public var tone: Tone {
        switch kind {
        case .equalizing: return .active
        case .standby, .bypassed, .starting, .stopped, .verifyingCapture: return .neutral
        case .recovering, .needsPermission, .captureBlocked, .noOutputDevice: return .warning
        case .failed: return .error
        }
    }
}

// MARK: - Output device transitions

/// What happened when the default output device changed, for the one-line notice
/// the window shows. Derived only from Core Audio's device list: there is no
/// Bluetooth API involved, so "disconnected" means the device left the list.
public enum OutputTransition: Equatable, Sendable {
    case none
    case connected(name: String)
    case switched(from: String, to: String)
    /// A Bluetooth output stopped being the default and is no longer listed.
    case bluetoothDisconnected(name: String, fallback: String)
    case allOutputsLost(previous: String)

    public static func classify(
        previous: AudioDeviceDescriptor?,
        current: AudioDeviceDescriptor?,
        available: [AudioDeviceDescriptor]
    ) -> OutputTransition {
        switch (previous, current) {
        case (nil, nil):
            return .none
        case (nil, let current?):
            return .connected(name: current.name)
        case (let previous?, nil):
            return .allOutputsLost(previous: previous.name)
        case (let previous?, let current?):
            guard previous.uid != current.uid else { return .none }
            let stillListed = available.contains { $0.uid == previous.uid }
            if previous.transport == .bluetooth && !stillListed {
                return .bluetoothDisconnected(name: previous.name, fallback: current.name)
            }
            return .switched(from: previous.name, to: current.name)
        }
    }

    public var message: String? {
        switch self {
        case .none:
            return nil
        case .connected(let name):
            return "Output is \(name)."
        case .switched(let from, let to):
            return "Output changed from \(from) to \(to)."
        case .bluetoothDisconnected(let name, let fallback):
            return "\(name) disconnected. macOS switched the output to \(fallback)."
        case .allOutputsLost(let previous):
            return "\(previous) went away and macOS reports no other output."
        }
    }
}
