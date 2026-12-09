import Foundation
import CoreAudio
import AudioToolbox

/// A Core Audio error with enough context to be actionable in a log or a
/// diagnostics panel.
///
/// `OSStatus` on its own is close to useless when something goes wrong three
/// layers down, because every HAL call returns the same handful of codes. Carrying
/// the selector and the operation turns "error -4" into "setting
/// kAudioHardwarePropertyDefaultOutputDevice failed".
public struct HALError: Error, CustomStringConvertible {
    public let status: OSStatus
    public let operation: String
    public let selector: AudioObjectPropertySelector?

    public init(status: OSStatus, operation: String, selector: AudioObjectPropertySelector? = nil) {
        self.status = status
        self.operation = operation
        self.selector = selector
    }

    /// Four-character codes are how Core Audio spells most of its errors.
    public static func fourCharacterCode(_ value: UInt32) -> String {
        let bytes = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
        if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
            return "'" + String(bytes: bytes, encoding: .ascii)! + "'"
        }
        return String(Int32(bitPattern: value))
    }

    public var description: String {
        var text = "\(operation) failed: \(HALError.fourCharacterCode(UInt32(bitPattern: status)))"
        if let selector { text += " (property \(HALError.fourCharacterCode(selector)))" }
        return text
    }

    public var localizedDescription: String { description }
}

/// Typed access to an `AudioObjectID`'s properties.
///
/// Every HAL property read is the same four-step dance: build an address, ask for
/// the data size, allocate, read. Doing it by hand at each call site is where
/// mismatched sizes and leaked allocations come from, so it is done once here.
public struct HALObject {
    public let id: AudioObjectID

    public init(_ id: AudioObjectID) {
        self.id = id
    }

    public static let system = HALObject(AudioObjectID(kAudioObjectSystemObject))

    public var isValid: Bool { id != AudioObjectID(kAudioObjectUnknown) }

    public static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    public func hasProperty(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> Bool {
        var address = HALObject.address(selector, scope: scope)
        return AudioObjectHasProperty(id, &address)
    }

    public func dataSize(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> UInt32 {
        var address = HALObject.address(selector, scope: scope)
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size)
        guard status == noErr else {
            throw HALError(status: status, operation: "AudioObjectGetPropertyDataSize", selector: selector)
        }
        return size
    }

    /// Read a fixed-size value.
    public func read<T>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        default defaultValue: T
    ) throws -> T {
        var address = HALObject.address(selector, scope: scope, element: element)
        var value = defaultValue
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        }
        guard status == noErr else {
            throw HALError(status: status, operation: "AudioObjectGetPropertyData", selector: selector)
        }
        return value
    }

    /// Read a variable-length array of fixed-size elements.
    public func readArray<T>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        of type: T.Type
    ) throws -> [T] {
        let byteCount = try dataSize(selector, scope: scope)
        let count = Int(byteCount) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        var address = HALObject.address(selector, scope: scope)
        var size = byteCount
        // Read into raw bytes and reinterpret. The HAL only ever returns plain
        // C structs here, and going through a byte buffer avoids having to
        // conjure an initial value for a type we know nothing about.
        var raw = [UInt8](repeating: 0, count: Int(byteCount))
        let status = raw.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, bytes.baseAddress!)
        }
        guard status == noErr else {
            throw HALError(status: status, operation: "AudioObjectGetPropertyData", selector: selector)
        }
        // The HAL may return fewer elements than the size query suggested.
        let actual = min(count, Int(size) / MemoryLayout<T>.stride)
        return raw.withUnsafeBytes { bytes in
            Array(bytes.bindMemory(to: T.self).prefix(actual))
        }
    }

    /// Read a CFString property. Core Audio hands back a +1 reference.
    public func readString(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> String {
        var address = HALObject.address(selector, scope: scope)
        var value: CFString? = nil
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else {
            throw HALError(status: status, operation: "AudioObjectGetPropertyData", selector: selector)
        }
        return value as String
    }

    public func write<T>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        value: T
    ) throws {
        var address = HALObject.address(selector, scope: scope, element: element)
        var value = value
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectSetPropertyData(
                id, &address, 0, nil, UInt32(MemoryLayout<T>.size), pointer)
        }
        guard status == noErr else {
            throw HALError(status: status, operation: "AudioObjectSetPropertyData", selector: selector)
        }
    }

    /// Read an `AudioStreamBasicDescription`, which is how both devices and taps
    /// describe their format.
    public func readStreamFormat(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> AudioStreamBasicDescription {
        try read(selector, scope: scope, default: AudioStreamBasicDescription())
    }
}
