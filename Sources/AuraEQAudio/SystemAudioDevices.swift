import Foundation
import CoreAudio
import AudioToolbox
import AuraEQCore

/// Reads the audio devices macOS currently has, and reports when that changes.
///
/// Everything here returns `AudioDeviceDescriptor` — a plain value from
/// `AuraEQCore` — rather than leaking `AudioObjectID`s upwards. Identifiers are
/// only meaningful while the device exists, and the rest of the app reasons about
/// devices across disconnects, so it works with UIDs instead.
public enum SystemAudioDevices {

    // MARK: - Reading

    public static func defaultOutputDeviceID() throws -> AudioObjectID {
        try HALObject.system.read(
            kAudioHardwarePropertyDefaultOutputDevice,
            default: AudioObjectID(kAudioObjectUnknown)
        )
    }

    public static func allDeviceIDs() throws -> [AudioObjectID] {
        try HALObject.system.readArray(kAudioHardwarePropertyDevices, of: AudioObjectID.self)
    }

    /// The number of output channels a device presents, summed across its streams.
    ///
    /// Zero means it is an input-only device, which is how input and output devices
    /// are told apart — there is no "is output" property.
    public static func outputChannelCount(_ deviceID: AudioObjectID) -> Int {
        let object = HALObject(deviceID)
        guard object.hasProperty(kAudioDevicePropertyStreamConfiguration,
                                 scope: kAudioDevicePropertyScopeOutput) else { return 0 }
        do {
            let byteCount = try object.dataSize(kAudioDevicePropertyStreamConfiguration,
                                                scope: kAudioDevicePropertyScopeOutput)
            guard byteCount > 0 else { return 0 }
            var address = HALObject.address(kAudioDevicePropertyStreamConfiguration,
                                            scope: kAudioDevicePropertyScopeOutput)
            var size = byteCount
            let raw = UnsafeMutableRawPointer.allocate(
                byteCount: Int(byteCount), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { raw.deallocate() }
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw)
            guard status == noErr else { return 0 }
            let list = UnsafeMutableAudioBufferListPointer(
                raw.assumingMemoryBound(to: AudioBufferList.self))
            return list.reduce(0) { $0 + Int($1.mNumberChannels) }
        } catch {
            return 0
        }
    }

    public static func transport(_ deviceID: AudioObjectID) -> DeviceTransport {
        let raw = (try? HALObject(deviceID).read(
            kAudioDevicePropertyTransportType, default: UInt32(0))) ?? 0
        switch raw {
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeUSB: return .usb
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI: return .displayPort
        case kAudioDeviceTransportTypeAirPlay: return .airPlay
        case kAudioDeviceTransportTypeVirtual: return .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return .aggregate
        default: return .other
        }
    }

    public static func descriptor(for deviceID: AudioObjectID) -> AudioDeviceDescriptor? {
        let object = HALObject(deviceID)
        guard object.isValid else { return nil }
        guard let uid = try? object.readString(kAudioDevicePropertyDeviceUID) else { return nil }
        let name = (try? object.readString(kAudioObjectPropertyName))
            ?? (try? object.readString(kAudioDevicePropertyDeviceNameCFString))
            ?? uid
        let sampleRate = (try? object.read(
            kAudioDevicePropertyNominalSampleRate, default: Double(0))) ?? 0
        return AudioDeviceDescriptor(
            uid: uid,
            name: name,
            transport: transport(deviceID),
            nominalSampleRate: sampleRate,
            outputChannelCount: outputChannelCount(deviceID)
        )
    }

    /// Every device that can play audio.
    ///
    /// AuraEQ's own aggregate devices are excluded: they are an implementation
    /// detail, they are created private, and offering one as an output would let a
    /// user route AuraEQ into itself.
    public static func outputDevices() -> [AudioDeviceDescriptor] {
        guard let ids = try? allDeviceIDs() else { return [] }
        return ids.compactMap { id -> AudioDeviceDescriptor? in
            guard outputChannelCount(id) > 0 else { return nil }
            guard let descriptor = descriptor(for: id) else { return nil }
            guard !descriptor.uid.hasPrefix(AggregateDevice.uidPrefix) else { return nil }
            return descriptor
        }
    }

    public static func defaultOutputDescriptor() -> AudioDeviceDescriptor? {
        guard let id = try? defaultOutputDeviceID() else { return nil }
        return descriptor(for: id)
    }

    public static func deviceID(forUID uid: String) -> AudioObjectID? {
        guard let ids = try? allDeviceIDs() else { return nil }
        for id in ids {
            if let found = try? HALObject(id).readString(kAudioDevicePropertyDeviceUID), found == uid {
                return id
            }
        }
        return nil
    }

    /// The audio process object for a process id, used to exclude AuraEQ from its
    /// own tap. Returns nil until the process has actually done audio IO, because
    /// the HAL has no process object for it before then.
    /// Audio process objects whose bundle identifier is `bundleID`.
    ///
    /// Used to leave *every* AuraEQ process out of the tap, not just this one. If
    /// two copies ever run at once, each excluding only itself, each captures the
    /// other's processed output: double equalisation at best, a feedback loop at
    /// worst. That was observed on 2026-12-17 after a relaunch raced a slow quit.
    public static func processObjectIDs(bundleID: String) -> [AudioObjectID] {
        guard let ids = try? HALObject.system.readArray(
            kAudioHardwarePropertyProcessObjectList, of: AudioObjectID.self) else { return [] }
        return ids.filter {
            (try? HALObject($0).readString(kAudioProcessPropertyBundleID)) == bundleID
        }
    }

    public static func processObjectID(forPID pid: pid_t) -> AudioObjectID? {
        var address = HALObject.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var inputPID = pid
        var objectID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &inputPID,
            &size,
            &objectID
        )
        guard status == noErr, objectID != AudioObjectID(kAudioObjectUnknown) else { return nil }
        return objectID
    }

    // MARK: - Change notifications

    /// A registered property listener, unregistered on deinit.
    ///
    /// Core Audio will keep calling a listener block after the owning object is
    /// gone unless it is explicitly removed, which is a crash waiting to happen.
    /// Tying removal to a token's lifetime makes forgetting impossible.
    public final class ListenerToken {
        private let objectID: AudioObjectID
        private var address: AudioObjectPropertyAddress
        private let block: AudioObjectPropertyListenerBlock
        private let queue: DispatchQueue
        private var isRegistered = false

        init(
            objectID: AudioObjectID,
            selector: AudioObjectPropertySelector,
            scope: AudioObjectPropertyScope,
            queue: DispatchQueue,
            handler: @escaping () -> Void
        ) throws {
            self.objectID = objectID
            self.address = HALObject.address(selector, scope: scope)
            self.queue = queue
            self.block = { _, _ in handler() }
            let status = AudioObjectAddPropertyListenerBlock(objectID, &address, queue, block)
            guard status == noErr else {
                throw HALError(status: status,
                               operation: "AudioObjectAddPropertyListenerBlock",
                               selector: selector)
            }
            isRegistered = true
        }

        deinit {
            guard isRegistered else { return }
            var address = self.address
            AudioObjectRemovePropertyListenerBlock(objectID, &address, queue, block)
        }
    }

    /// Fires when the user changes the default output device.
    public static func observeDefaultOutputDevice(
        queue: DispatchQueue,
        handler: @escaping () -> Void
    ) throws -> ListenerToken {
        try ListenerToken(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice,
            scope: kAudioObjectPropertyScopeGlobal,
            queue: queue,
            handler: handler
        )
    }

    /// Fires when devices appear or disappear — a Bluetooth headphone connecting
    /// or disconnecting, a cable going in.
    public static func observeDeviceList(
        queue: DispatchQueue,
        handler: @escaping () -> Void
    ) throws -> ListenerToken {
        try ListenerToken(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDevices,
            scope: kAudioObjectPropertyScopeGlobal,
            queue: queue,
            handler: handler
        )
    }

    /// Fires when a device starts or stops running for any client. Used while
    /// AuraEQ is dormant: another process starting playback is what wakes it.
    public static func observeRunningSomewhere(
        deviceID: AudioObjectID,
        queue: DispatchQueue,
        handler: @escaping () -> Void
    ) throws -> ListenerToken {
        try ListenerToken(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            scope: kAudioObjectPropertyScopeGlobal,
            queue: queue,
            handler: handler
        )
    }

    /// Whether any audio process not in `excluded` is running output right now.
    ///
    /// `kAudioProcessPropertyIsRunningOutput` is per process, not per device. A
    /// process playing to a different device counts too, which errs towards
    /// keeping AuraEQ's stream: the safe direction.
    public static func isAnyProcessRunningOutput(excluding excluded: Set<AudioObjectID>) -> Bool {
        guard let processes = try? HALObject.system.readArray(
            kAudioHardwarePropertyProcessObjectList, of: AudioObjectID.self) else { return true }
        for process in processes where !excluded.contains(process) {
            var address = HALObject.address(kAudioProcessPropertyIsRunningOutput)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(process, &address, 0, nil, &size, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }

    /// Fires when a device's sample rate changes under us, which happens when an
    /// application asks for a rate the device can switch to.
    public static func observeSampleRate(
        deviceID: AudioObjectID,
        queue: DispatchQueue,
        handler: @escaping () -> Void
    ) throws -> ListenerToken {
        try ListenerToken(
            objectID: deviceID,
            selector: kAudioDevicePropertyNominalSampleRate,
            scope: kAudioObjectPropertyScopeGlobal,
            queue: queue,
            handler: handler
        )
    }
}
