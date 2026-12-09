import Testing
import Foundation
@testable import AuraEQCore

struct HeadphoneMatcherTests {

    @Test("The XM5 is recognised from the names macOS actually reports")
    func recognisesXM5() {
        let names = [
            "WH-1000XM5",
            "Sony WH-1000XM5",
            "WH-1000XM5 (Guruge)",
            "wh-1000xm5",
            "WH1000XM5",
            "WH 1000 XM5",
            "LE_WH-1000XM5",
            "Thevindu's WH-1000XM5",
        ]
        for name in names {
            #expect(HeadphoneMatcher.modelKey(forDeviceNamed: name) == "sony-wh-1000xm5",
                    Comment(rawValue: name))
        }
    }

    @Test("Nearby Sony models are not mistaken for the XM5")
    func rejectsNearbyModels() {
        // Getting this wrong would silently apply the wrong correction curve, which
        // is worse than applying none.
        let names = [
            "WH-1000XM4",
            "Sony WH-1000XM3",
            "WH-1000XM2",
            "WH-1000XM6",
            "WF-1000XM5",          // the earbuds, a different response entirely
            "Sony WF-1000XM5",
            "WH-CH520",
            "AirPods Pro",
            "MacBook Pro Speakers",
            "External Headphones",
        ]
        for name in names {
            #expect(HeadphoneMatcher.modelKey(forDeviceNamed: name) == nil, Comment(rawValue: name))
        }
    }

    @Test("Normalisation strips the punctuation and spacing that varies between names")
    func normalisation() {
        #expect(HeadphoneMatcher.normalise("WH-1000XM5") == "wh1000xm5")
        #expect(HeadphoneMatcher.normalise("WH_1000 XM5!") == "wh1000xm5")
        #expect(HeadphoneMatcher.normalise("") == "")
    }

    @Test("A known model key maps back to a display name")
    func modelNameLookup() {
        #expect(HeadphoneMatcher.modelName(forModelKey: "sony-wh-1000xm5") == "Sony WH-1000XM5")
        #expect(HeadphoneMatcher.modelName(forModelKey: "nonexistent") == nil)
    }
}

struct OutputDeviceStateTests {

    @Test("A recognised headphone is only reported when a device is actually connected")
    func requiresAConnectedDevice() {
        // Guards against the UI showing a connection status derived from a
        // remembered device rather than from the current output.
        let noDevice = OutputDeviceState(device: nil, recognisedModelKey: "sony-wh-1000xm5")
        #expect(noDevice.hasRecognisedHeadphones == false)
        #expect(noDevice.displayName == "No output device")

        let connected = OutputDeviceState(
            device: AudioDeviceDescriptor(uid: "uid-1", name: "WH-1000XM5", transport: .bluetooth),
            recognisedModelKey: "sony-wh-1000xm5"
        )
        #expect(connected.hasRecognisedHeadphones)
        #expect(connected.isBluetooth)
        #expect(connected.displayName == "WH-1000XM5")
    }

    @Test("An unrecognised device reports no model")
    func unrecognisedDevice() {
        let state = OutputDeviceState(
            device: AudioDeviceDescriptor(uid: "uid-2", name: "MacBook Pro Speakers", transport: .builtIn),
            recognisedModelKey: nil
        )
        #expect(state.hasRecognisedHeadphones == false)
        #expect(state.isBluetooth == false)
    }

    @Test("A device descriptor round-trips through JSON")
    func descriptorCoding() throws {
        let original = AudioDeviceDescriptor(
            uid: "BlueTooth-WH-1000XM5", name: "WH-1000XM5",
            transport: .bluetooth, nominalSampleRate: 48_000, outputChannelCount: 2)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AudioDeviceDescriptor.self, from: data)
        #expect(decoded == original)
    }
}
