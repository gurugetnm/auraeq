import Foundation

/// Decides what should happen when the output device changes.
///
/// A pure function rather than a method on the view model, because this is the
/// logic most likely to be wrong in a way the user notices — a correction applied
/// to the wrong headphones, or an equaliser that quietly stays on for the laptop
/// speakers — and it is only testable if it does not touch Core Audio or the
/// settings file.
public enum DeviceActivationPolicy {

    public struct Input {
        /// The device that is now the default output, or nil if there is none.
        public let device: AudioDeviceDescriptor?
        /// The model AuraEQ recognised, if any, after any manual override.
        public let recognisedModelKey: String?
        /// A remembered profile for this device, if one exists.
        public let profile: DeviceProfile?
        /// The preset that was selected before the device changed.
        public let currentPresetID: UUID?
        /// The headphone model the current preset was measured for, if any.
        public let currentPresetModelKey: String?
        /// Whether the current preset exists in the library at all.
        public let currentPresetExists: Bool
        public let eqEnabled: Bool
        public let usePerDeviceProfiles: Bool
        public let bypassOnUnknownDevice: Bool
        /// Whether a measured correction is available for the recognised model.
        public let correctionAvailable: Bool

        public init(
            device: AudioDeviceDescriptor?,
            recognisedModelKey: String?,
            profile: DeviceProfile?,
            currentPresetID: UUID?,
            currentPresetModelKey: String?,
            currentPresetExists: Bool,
            eqEnabled: Bool,
            usePerDeviceProfiles: Bool,
            bypassOnUnknownDevice: Bool,
            correctionAvailable: Bool
        ) {
            self.device = device
            self.recognisedModelKey = recognisedModelKey
            self.profile = profile
            self.currentPresetID = currentPresetID
            self.currentPresetModelKey = currentPresetModelKey
            self.currentPresetExists = currentPresetExists
            self.eqEnabled = eqEnabled
            self.usePerDeviceProfiles = usePerDeviceProfiles
            self.bypassOnUnknownDevice = bypassOnUnknownDevice
            self.correctionAvailable = correctionAvailable
        }
    }

    public struct Decision: Equatable {
        /// The preset to select, or nil to leave the selection alone.
        public let presetID: UUID?
        public let eqEnabled: Bool
        /// Whether the measured correction layer should be switched on. Nil means
        /// leave the device's existing choice alone.
        public let applyCorrection: Bool?
        /// Why, in one line, for the window and for the log.
        public let reason: String

        public init(presetID: UUID?, eqEnabled: Bool, applyCorrection: Bool?, reason: String) {
            self.presetID = presetID
            self.eqEnabled = eqEnabled
            self.applyCorrection = applyCorrection
            self.reason = reason
        }
    }

    public static func decide(_ input: Input) -> Decision {
        // No output device: nothing to equalise, and nothing to decide about a
        // preset. Keeping the EQ "on" here would mean it springs to life on
        // whatever device appears next.
        guard let device = input.device else {
            return Decision(
                presetID: nil,
                eqEnabled: false,
                applyCorrection: nil,
                reason: "No output device."
            )
        }

        // A preset measured for one headphone must never stay selected on
        // another. This is checked before anything else, because applying one
        // model's correction to a different model is worse than doing nothing.
        let presetBelongsElsewhere = input.currentPresetModelKey != nil
            && input.currentPresetModelKey != input.recognisedModelKey
        let presetMissing = input.currentPresetID != nil && !input.currentPresetExists

        // A remembered choice for this exact device wins, as long as it is still
        // valid.
        if input.usePerDeviceProfiles, let profile = input.profile {
            let remembered = profile.presetID
            let rememberedIsUsable = remembered != nil && !presetMissing
            return Decision(
                presetID: rememberedIsUsable ? remembered : (presetBelongsElsewhere || presetMissing
                    ? BuiltInPresets.Identifier.flat : nil),
                eqEnabled: profile.eqEnabled,
                applyCorrection: profile.applyHeadphoneCorrection,
                reason: "Using the settings remembered for \(profile.deviceName)."
            )
        }

        if presetBelongsElsewhere || presetMissing {
            let recognised = input.recognisedModelKey != nil
            return Decision(
                presetID: BuiltInPresets.Identifier.flat,
                eqEnabled: recognised ? input.eqEnabled : !input.bypassOnUnknownDevice && input.eqEnabled,
                applyCorrection: recognised && input.correctionAvailable ? true : false,
                reason: presetMissing
                    ? "The selected preset no longer exists, so AuraEQ went back to Flat."
                    : "That preset was measured for different headphones, so AuraEQ went "
                        + "back to Flat on \(device.name)."
            )
        }

        // A recognised headphone with a measured correction and no remembered
        // choice: switch the correction on. That is the whole point of
        // recognising it, and the correction is labelled as measured in the
        // window, so it is not a hidden change.
        if input.recognisedModelKey != nil {
            return Decision(
                presetID: nil,
                eqEnabled: input.eqEnabled,
                applyCorrection: input.correctionAvailable ? true : nil,
                reason: input.correctionAvailable
                    ? "Recognised these headphones and switched their measured correction on."
                    : "Recognised these headphones, but AuraEQ has no measurement for them."
            )
        }

        // Not a recognised headphone.
        if input.bypassOnUnknownDevice {
            return Decision(
                presetID: nil,
                eqEnabled: false,
                applyCorrection: false,
                reason: "\(device.name) is not a headphone AuraEQ knows, so the equaliser is bypassed."
            )
        }

        return Decision(
            presetID: nil,
            eqEnabled: input.eqEnabled,
            applyCorrection: false,
            reason: "\(device.name) is not a recognised headphone; no correction applied."
        )
    }
}
