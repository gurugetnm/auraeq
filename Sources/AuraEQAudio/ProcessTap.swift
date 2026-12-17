import Foundation
import CoreAudio
import AudioToolbox

/// A Core Audio process tap: the driverless way to capture what other
/// applications are sending to an output device.
///
/// Available from macOS 14.2. The tap AuraEQ creates is:
///
/// * **scoped to one output device**, so its format matches that device's stream
///   and the sample rate and channel count are preserved rather than being forced
///   through a stereo mixdown;
/// * **exclusive of AuraEQ's own audio process**, which is what prevents a
///   feedback loop — the audio AuraEQ writes to the device is not captured by the
///   tap that feeds AuraEQ;
/// * **private**, so no other application sees it;
/// * **muted only while tapped**, so the original uncorrected audio stops reaching
///   the hardware exactly while AuraEQ is rendering, and comes back on its own if
///   AuraEQ quits, crashes or stalls.
///
/// That last point is the safety property the whole design rests on: nothing has
/// to run on the way out for the user to get their audio back.
public final class ProcessTap {

    public enum MuteBehaviour {
        /// Capture without silencing anything. The original audio still plays, so
        /// this is for probing whether capture works at all — never for
        /// equalising, where it would double the audio.
        case unmuted
        /// Silence the original audio only while the tap is being read.
        case mutedWhenTapped

        var catValue: CATapMuteBehavior {
            switch self {
            case .unmuted: return .unmuted
            case .mutedWhenTapped: return .mutedWhenTapped
            }
        }
    }

    public private(set) var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    public let uid: String
    public let deviceUID: String
    public private(set) var muteBehaviour: MuteBehaviour
    public let excludedProcessCount: Int
    /// Kept so the mute behaviour can be changed on the live tap.
    private let tapDescription: CATapDescription

    /// The format the tap will deliver, read back from the tap itself rather than
    /// assumed. A device-scoped tap matches its device's stream, and that is not
    /// something to guess about.
    public private(set) var format: AudioStreamBasicDescription

    private var isDestroyed = false

    /// Create a tap on one output device.
    ///
    /// - Parameters:
    ///   - deviceUID: the output device to capture.
    ///   - excludedProcessObjectIDs: audio process objects to leave out. AuraEQ's
    ///     own belongs here; without it the tap captures AuraEQ's output and feeds
    ///     it back in.
    ///   - muteBehaviour: see `MuteBehaviour`.
    ///
    /// Must not be called on the main thread: creating HAL objects makes Core
    /// Audio call back into the process, and on the main queue that deadlocks.
    public init(
        deviceUID: String,
        excludedProcessObjectIDs: [AudioObjectID],
        muteBehaviour: MuteBehaviour,
        name: String = "AuraEQ System Tap"
    ) throws {
        self.deviceUID = deviceUID
        self.muteBehaviour = muteBehaviour
        self.excludedProcessCount = excludedProcessObjectIDs.count

        let description = CATapDescription(
            excludingProcesses: excludedProcessObjectIDs,
            deviceUID: deviceUID,
            stream: 0
        )
        description.name = name
        description.isPrivate = true
        description.muteBehavior = muteBehaviour.catValue
        description.uuid = UUID()
        self.uid = description.uuid.uuidString
        self.tapDescription = description

        var createdID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(description, &createdID)
        guard status == noErr, createdID != AudioObjectID(kAudioObjectUnknown) else {
            throw HALError(status: status, operation: "AudioHardwareCreateProcessTap")
        }
        self.tapID = createdID

        do {
            self.format = try HALObject(createdID).readStreamFormat(kAudioTapPropertyFormat)
        } catch {
            AudioHardwareDestroyProcessTap(createdID)
            self.tapID = AudioObjectID(kAudioObjectUnknown)
            self.format = AudioStreamBasicDescription()
            throw error
        }

        guard format.mSampleRate > 0, format.mChannelsPerFrame > 0 else {
            AudioHardwareDestroyProcessTap(createdID)
            self.tapID = AudioObjectID(kAudioObjectUnknown)
            throw HALError(status: kAudio_ParamError,
                           operation: "process tap reported an unusable format")
        }
    }

    /// The UID Core Audio knows this tap by, which is what an aggregate device's
    /// tap list refers to.
    public func readTapUID() throws -> String {
        try HALObject(tapID).readString(kAudioTapPropertyUID)
    }

    /// Change whether the tap silences the audio it captures, on the live tap.
    ///
    /// `kAudioTapPropertyDescription` is documented as settable on an existing tap
    /// (AudioHardware.h). This is what lets AuraEQ start unmuted and engage the
    /// mute only once audio is proven to be flowing, without rebuilding the tap
    /// and aggregate device.
    public func setMuteBehaviour(_ behaviour: MuteBehaviour) throws {
        guard !isDestroyed else { return }
        tapDescription.muteBehavior = behaviour.catValue
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyDescription,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var reference: Unmanaged<CATapDescription> = Unmanaged.passUnretained(tapDescription)
        let status = AudioObjectSetPropertyData(
            tapID, &address, 0, nil,
            UInt32(MemoryLayout<Unmanaged<CATapDescription>>.size), &reference)
        guard status == noErr else {
            throw HALError(status: status, operation: "set kAudioTapPropertyDescription")
        }
        muteBehaviour = behaviour
    }

    public var sampleRate: Double { format.mSampleRate }
    public var channelCount: Int { Int(format.mChannelsPerFrame) }

    /// Tear the tap down. Idempotent, and called from `deinit` as a backstop.
    public func destroy() {
        guard !isDestroyed, tapID != AudioObjectID(kAudioObjectUnknown) else { return }
        isDestroyed = true
        AudioHardwareDestroyProcessTap(tapID)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit {
        destroy()
    }
}
