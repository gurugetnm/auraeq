import Testing
import Foundation
@testable import AuraEQCore

struct OutputIdlePolicyTests {
    func tracker(_ seconds: TimeInterval = 2) -> OutputIdleTracker {
        OutputIdleTracker(policy: OutputIdlePolicy(releaseAfter: seconds))
    }

    @Test("Releases only after both signals have held for the whole hold time")
    func releasesAfterHold() {
        var t = tracker()
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 10); #expect(!released) }
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 11.5); #expect(!released) }
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 12); #expect(released) }
    }

    @Test("A quiet passage while the player keeps its stream never releases")
    func quietPassageKeepsStream() {
        var t = tracker()
        for second in 0..<120 {
            let released = t.observe(otherAudioRunning: true, inputSilent: true, at: Double(second))
            #expect(!released)
        }
    }

    @Test("Any audio, or the player restarting, resets the hold")
    func activityResets() {
        var t = tracker()
        _ = t.observe(otherAudioRunning: false, inputSilent: true, at: 0)
        _ = t.observe(otherAudioRunning: false, inputSilent: false, at: 1.9)
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 2.5); #expect(!released) }
        _ = t.observe(otherAudioRunning: true, inputSilent: true, at: 3)
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 4.9); #expect(!released) }
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 6.9); #expect(released) }
    }

    @Test("Disabled never releases")
    func disabled() {
        var t = OutputIdleTracker(policy: .disabled)
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 0); #expect(!released) }
        do { let released = t.observe(otherAudioRunning: false, inputSilent: true, at: 1_000); #expect(!released) }
    }

    @Test("Bluetooth-only policies leave wired and built-in outputs alone")
    func bluetoothOnly() {
        #expect(OutputIdlePolicy().applies(toBluetooth: true))
        #expect(!OutputIdlePolicy().applies(toBluetooth: false))
        #expect(OutputIdlePolicy(bluetoothOnly: false).applies(toBluetooth: false))
        #expect(!OutputIdlePolicy.disabled.applies(toBluetooth: true))
    }

    @Test("The hold time is clamped to a sane range")
    func clamped() {
        #expect(OutputIdlePolicy(releaseAfter: 0).releaseAfter == OutputIdlePolicy.releaseAfterRange.lowerBound)
        #expect(OutputIdlePolicy(releaseAfter: 1e6).releaseAfter == OutputIdlePolicy.releaseAfterRange.upperBound)
    }

    @Test("Settings written before multipoint support decode with it on")
    func settingsDefault() throws {
        let old = #"{"schemaVersion":1}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.bluetoothMultipointCompatibility)
        #expect(settings.releaseOutputAfterSeconds == OutputIdlePolicy.defaultReleaseAfter)
    }
}
