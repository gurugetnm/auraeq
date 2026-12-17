import Foundation

/// When to let go of the output device because nothing is playing.
///
/// Why this exists: AuraEQ's IOProc, once running, keeps the output device
/// running for ever, even in digital silence. On a Bluetooth headphone that keeps
/// the Mac's A2DP stream open, and a multipoint headphone (measured with the Sony
/// WH-1000XM5 and a second phone, 2026-12-17) will not switch to the other
/// source while it is. Releasing the device when the Mac is idle restores the
/// native behaviour.
///
/// "Idle" needs two signals together, held for `releaseAfter` seconds:
/// * **no other process is running audio output.** This is what tells a pause
///   from a quiet passage: Spotify keeps its output running through quiet music
///   and stops it about 1.5 s after a pause (measured). Level alone cannot tell
///   the two apart;
/// * **the captured input is digitally silent**, as a guard against acting on a
///   stale process list.
public struct OutputIdlePolicy: Equatable, Sendable {
    public var isEnabled: Bool
    /// Seconds both signals must hold before the output is released.
    public var releaseAfter: TimeInterval
    /// Apply only to Bluetooth outputs, where the held stream blocks multipoint.
    public var bluetoothOnly: Bool

    public static let defaultReleaseAfter: TimeInterval = 2
    public static let releaseAfterRange: ClosedRange<TimeInterval> = 0.5...60

    public init(isEnabled: Bool = true,
                releaseAfter: TimeInterval = OutputIdlePolicy.defaultReleaseAfter,
                bluetoothOnly: Bool = true) {
        self.isEnabled = isEnabled
        self.releaseAfter = min(max(releaseAfter, Self.releaseAfterRange.lowerBound),
                                Self.releaseAfterRange.upperBound)
        self.bluetoothOnly = bluetoothOnly
    }

    public static let disabled = OutputIdlePolicy(isEnabled: false)

    /// Whether the policy applies to an output with this transport.
    public func applies(toBluetooth isBluetooth: Bool) -> Bool {
        isEnabled && (isBluetooth || !bluetoothOnly)
    }
}

/// The hysteresis behind `OutputIdlePolicy`, as a value so it can be tested
/// without hardware. Feed it one observation per poll; it answers whether to
/// release now.
public struct OutputIdleTracker: Equatable, Sendable {
    public let policy: OutputIdlePolicy
    public private(set) var idleSince: TimeInterval?

    public init(policy: OutputIdlePolicy) {
        self.policy = policy
    }

    /// - Parameters:
    ///   - otherAudioRunning: some process other than AuraEQ is running output.
    ///   - inputSilent: the tap delivered only digital silence since the last poll.
    ///   - now: a monotonic time in seconds.
    /// - Returns: true once both have indicated idle for `releaseAfter` seconds.
    public mutating func observe(otherAudioRunning: Bool, inputSilent: Bool,
                                 at now: TimeInterval) -> Bool {
        guard policy.isEnabled, !otherAudioRunning, inputSilent else {
            idleSince = nil
            return false
        }
        let since = idleSince ?? now
        idleSince = since
        return now - since >= policy.releaseAfter
    }

    public mutating func reset() { idleSince = nil }
}
