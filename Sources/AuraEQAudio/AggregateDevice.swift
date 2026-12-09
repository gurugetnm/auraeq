import Foundation
import CoreAudio
import AudioToolbox

/// A private aggregate device that pairs a real output device with a process tap.
///
/// This is what makes the capture-process-replay loop work in a single callback.
/// The aggregate holds:
///
/// * the real output device as its only sub-device, **and as its clock source** —
///   the output device drives the IO cycle. An aggregate containing only a tap
///   never fires its IOProc at all, which would silently mean the tap's mute never
///   engages and nothing is ever processed;
/// * the tap in its tap list, which surfaces the captured audio as the
///   aggregate's input.
///
/// One `AudioDeviceIOProc` on this device therefore receives the tapped audio and
/// the output buffers to fill, already on the same clock. No resampling, no drift
/// correction, no ring buffer between two independent devices.
public final class AggregateDevice {

    /// Marks AuraEQ's aggregates so they can be recognised and filtered out of the
    /// output device list, and so a stale one left by a crash can be identified.
    public static let uidPrefix = "com.gurugetnm.auraeq.aggregate."

    public private(set) var deviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    public let uid: String
    private var isDestroyed = false

    /// Build the aggregate.
    ///
    /// Must not be called on the main thread — see `ProcessTap.init`.
    public init(outputDeviceUID: String, tapUID: String, name: String = "AuraEQ Output") throws {
        let uid = AggregateDevice.uidPrefix + UUID().uuidString
        self.uid = uid

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: uid,
            // Private: the aggregate does not appear in Sound settings or in other
            // applications' device lists. An equaliser has no business adding a
            // device the user has to understand.
            kAudioAggregateDeviceIsPrivateKey: true,
            // Not stacked: this is one device plus a tap, not a multi-output.
            kAudioAggregateDeviceIsStackedKey: false,
            // Start the tap with the device, so the first IO cycle already has audio.
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputDeviceUID],
            ],
            // The real output device is the clock. See the type comment.
            kAudioAggregateDeviceClockDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    // The tap and the output device run off the same clock, so
                    // drift compensation would only add latency and resampling.
                    kAudioSubTapDriftCompensationKey: false,
                ],
            ],
        ]

        var createdID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &createdID)
        guard status == noErr, createdID != AudioObjectID(kAudioObjectUnknown) else {
            throw HALError(status: status, operation: "AudioHardwareCreateAggregateDevice")
        }
        self.deviceID = createdID
    }

    public var object: HALObject { HALObject(deviceID) }

    /// The aggregate's current sample rate.
    public func sampleRate() throws -> Double {
        try object.read(kAudioDevicePropertyNominalSampleRate, default: Double(0))
    }

    /// Ask the aggregate to run at a given rate. Best effort: the underlying device
    /// may refuse, in which case the real rate is whatever it reports afterwards.
    public func setSampleRate(_ rate: Double) {
        try? object.write(kAudioDevicePropertyNominalSampleRate, value: rate)
    }

    /// The buffer size, in frames, that the IOProc will be called with.
    public func bufferFrameSize() throws -> UInt32 {
        try object.read(kAudioDevicePropertyBufferFrameSize, default: UInt32(0))
    }

    /// Latency the device reports for its output path, in frames. Reported as a
    /// measurement from the HAL, not an estimate.
    public func outputLatencyFrames() -> UInt32 {
        let latency = (try? object.read(kAudioDevicePropertyLatency,
                                        scope: kAudioDevicePropertyScopeOutput,
                                        default: UInt32(0))) ?? 0
        let safetyOffset = (try? object.read(kAudioDevicePropertySafetyOffset,
                                             scope: kAudioDevicePropertyScopeOutput,
                                             default: UInt32(0))) ?? 0
        return latency + safetyOffset
    }

    public func destroy() {
        guard !isDestroyed, deviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        isDestroyed = true
        AudioHardwareDestroyAggregateDevice(deviceID)
        deviceID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit {
        destroy()
    }

    /// Remove aggregates left behind by a previous AuraEQ process that did not exit
    /// cleanly.
    ///
    /// A private aggregate should not outlive its creator, but a hard kill can
    /// leave one registered. Sweeping them at launch keeps the device list from
    /// accumulating debris across crashes.
    @discardableResult
    public static func destroyOrphans() -> Int {
        guard let ids = try? SystemAudioDevices.allDeviceIDs() else { return 0 }
        var removed = 0
        for id in ids {
            guard let uid = try? HALObject(id).readString(kAudioDevicePropertyDeviceUID),
                  uid.hasPrefix(uidPrefix) else { continue }
            if AudioHardwareDestroyAggregateDevice(id) == noErr { removed += 1 }
        }
        return removed
    }
}
