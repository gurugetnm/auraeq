import Testing
import Foundation
@testable import AuraEQCore

private let xm5 = AudioDeviceDescriptor(
    uid: "bt-xm5", name: "WH-1000XM5", transport: .bluetooth,
    nominalSampleRate: 44_100, outputChannelCount: 2)

private let speakers = AudioDeviceDescriptor(
    uid: "builtin", name: "MacBook Pro Speakers", transport: .builtIn,
    nominalSampleRate: 48_000, outputChannelCount: 2)

private func input(
    device: AudioDeviceDescriptor? = xm5,
    modelKey: String? = "sony-wh-1000xm5",
    profile: DeviceProfile? = nil,
    presetID: UUID? = BuiltInPresets.Identifier.flat,
    presetModelKey: String? = nil,
    presetExists: Bool = true,
    eqEnabled: Bool = true,
    perDevice: Bool = false,
    bypassUnknown: Bool = true,
    correctionAvailable: Bool = true
) -> DeviceActivationPolicy.Input {
    DeviceActivationPolicy.Input(
        device: device,
        recognisedModelKey: modelKey,
        profile: profile,
        currentPresetID: presetID,
        currentPresetModelKey: presetModelKey,
        currentPresetExists: presetExists,
        eqEnabled: eqEnabled,
        usePerDeviceProfiles: perDevice,
        bypassOnUnknownDevice: bypassUnknown,
        correctionAvailable: correctionAvailable
    )
}

@Suite("Device activation policy")
struct DeviceActivationPolicyTests {

    @Test("Recognising the XM5 switches its measured correction on")
    func recognisedHeadphoneEnablesCorrection() {
        let decision = DeviceActivationPolicy.decide(input())
        #expect(decision.applyCorrection == true)
        #expect(decision.eqEnabled)
        // The preset the user had is left alone: recognising the headphones is a
        // reason to correct them, not to override a listening choice.
        #expect(decision.presetID == nil)
    }

    @Test("A recognised headphone with no measurement does not pretend to have one")
    func recognisedWithoutMeasurement() {
        let decision = DeviceActivationPolicy.decide(input(correctionAvailable: false))
        #expect(decision.applyCorrection == nil)
        #expect(decision.reason.contains("no measurement"))
    }

    @Test("Losing the output device turns the equaliser off")
    func noDeviceDisables() {
        let decision = DeviceActivationPolicy.decide(input(device: nil, modelKey: nil))
        #expect(!decision.eqEnabled)
        #expect(decision.applyCorrection == nil)
    }

    @Test("An unrecognised device is bypassed when that setting is on")
    func unknownDeviceBypassed() {
        let decision = DeviceActivationPolicy.decide(
            input(device: speakers, modelKey: nil))
        #expect(!decision.eqEnabled)
        #expect(decision.applyCorrection == false)
        #expect(decision.reason.contains("MacBook Pro Speakers"))
    }

    @Test("An unrecognised device keeps the equaliser on when bypass is off")
    func unknownDeviceNotBypassed() {
        let decision = DeviceActivationPolicy.decide(
            input(device: speakers, modelKey: nil, bypassUnknown: false))
        #expect(decision.eqEnabled)
        // Still no correction: there is no measurement for an unknown device.
        #expect(decision.applyCorrection == false)
    }

    @Test("A preset measured for other headphones is never carried across")
    func presetForOtherHeadphonesIsDropped() {
        // The XM5 Reference preset, while the output is the built-in speakers.
        let decision = DeviceActivationPolicy.decide(input(
            device: speakers,
            modelKey: nil,
            presetID: BuiltInPresets.Identifier.xm5Reference,
            presetModelKey: "sony-wh-1000xm5"
        ))
        #expect(decision.presetID == BuiltInPresets.Identifier.flat)
        #expect(decision.applyCorrection == false)
        #expect(decision.reason.contains("different headphones"))
    }

    @Test("A preset measured for the headphones that are connected is kept")
    func matchingPresetIsKept() {
        let decision = DeviceActivationPolicy.decide(input(
            presetID: BuiltInPresets.Identifier.xm5Reference,
            presetModelKey: "sony-wh-1000xm5"
        ))
        #expect(decision.presetID == nil)
    }

    @Test("A deleted preset falls back to Flat rather than leaving a dangling selection")
    func deletedPresetFallsBack() {
        let decision = DeviceActivationPolicy.decide(input(
            presetID: UUID(), presetExists: false))
        #expect(decision.presetID == BuiltInPresets.Identifier.flat)
        #expect(decision.reason.contains("no longer exists"))
    }

    @Test("A remembered profile for this device wins over the automatic choice")
    func rememberedProfileWins() {
        var profile = DeviceProfile(deviceUID: xm5.uid, deviceName: xm5.name)
        profile.presetID = BuiltInPresets.Identifier.hipHop
        profile.eqEnabled = false
        profile.applyHeadphoneCorrection = false

        let decision = DeviceActivationPolicy.decide(
            input(profile: profile, perDevice: true))
        #expect(decision.presetID == BuiltInPresets.Identifier.hipHop)
        #expect(!decision.eqEnabled)
        // The user turned the correction off for this device; recognising the
        // model must not turn it back on behind their back.
        #expect(decision.applyCorrection == false)
    }

    @Test("A remembered profile pointing at a deleted preset falls back to Flat")
    func rememberedProfileWithDeletedPreset() {
        var profile = DeviceProfile(deviceUID: xm5.uid, deviceName: xm5.name)
        profile.presetID = UUID()
        let decision = DeviceActivationPolicy.decide(input(
            profile: profile, presetID: profile.presetID, presetExists: false, perDevice: true))
        #expect(decision.presetID == BuiltInPresets.Identifier.flat)
    }

    @Test("Every decision explains itself")
    func everyDecisionHasAReason() {
        let cases = [
            input(),
            input(device: nil, modelKey: nil),
            input(device: speakers, modelKey: nil),
            input(correctionAvailable: false),
            input(presetID: UUID(), presetExists: false)
        ]
        for one in cases {
            let decision = DeviceActivationPolicy.decide(one)
            #expect(!decision.reason.isEmpty)
            #expect(decision.reason.hasSuffix("."))
        }
    }
}
