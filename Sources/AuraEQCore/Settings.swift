import Foundation
import AuraEQDSP

/// A per-device remembered choice.
public struct DeviceProfile: Codable, Equatable, Sendable {
    public var deviceUID: String
    public var deviceName: String
    public var presetID: UUID?
    public var eqEnabled: Bool
    /// Manual model override, when name matching got it wrong or the device was
    /// renamed.
    public var modelKeyOverride: String?
    public var applyHeadphoneCorrection: Bool
    public var correctionStrength: Double

    public init(
        deviceUID: String,
        deviceName: String,
        presetID: UUID? = nil,
        eqEnabled: Bool = true,
        modelKeyOverride: String? = nil,
        applyHeadphoneCorrection: Bool = false,
        correctionStrength: Double = 1.0
    ) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.presetID = presetID
        self.eqEnabled = eqEnabled
        self.modelKeyOverride = modelKeyOverride
        self.applyHeadphoneCorrection = applyHeadphoneCorrection
        self.correctionStrength = correctionStrength
    }
}

/// How the interface chooses between light and dark.
public enum AppearancePreference: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Everything AuraEQ persists, in one serialisable value.
///
/// Versioned from the start: a settings file that cannot say which schema it is
/// becomes unmigratable the first time the shape changes.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var launchAtLogin: Bool
    public var automaticHeadphoneDetection: Bool
    /// Switch to a device's remembered preset when the output device changes.
    public var usePerDeviceProfiles: Bool
    /// Reload the preset that was active at quit.
    public var restorePreviousPreset: Bool
    public var automaticPreamp: Bool
    /// With the automatic preamp on: keep presets about as loud as Flat and let the
    /// output limiter catch peaks (true), or cancel the whole boost so the limiter
    /// never acts, at the cost of quieter presets (false).
    public var matchPresetVolume: Bool
    /// Release a Bluetooth output when nothing is playing, so a multipoint
    /// headphone can switch to its other source. See `OutputIdlePolicy`.
    public var bluetoothMultipointCompatibility: Bool
    /// How long the Mac must be idle before the output is released.
    public var releaseOutputAfterSeconds: Double
    /// Bypass the EQ entirely when the output is not a recognised headphone.
    public var bypassOnUnknownDevice: Bool
    public var showMenuBarIcon: Bool
    public var showMainWindowAtLaunch: Bool
    public var selectedPresetID: UUID?
    public var eqEnabled: Bool
    public var deviceProfiles: [String: DeviceProfile]
    public var userPresets: [Preset]
    /// Set once the user has confirmed audio is actually flowing through the tap, so
    /// AuraEQ never engages a muting tap on a Mac where the permission was refused.
    public var audioCapturePermissionConfirmed: Bool
    /// Light, dark, or follow the system.
    public var appearance: AppearancePreference
    /// The preamp the user set by hand, used when the automatic preamp is off.
    public var manualPreampDB: Double

    public init(
        schemaVersion: Int = AppSettings.currentSchemaVersion,
        launchAtLogin: Bool = false,
        automaticHeadphoneDetection: Bool = true,
        usePerDeviceProfiles: Bool = true,
        restorePreviousPreset: Bool = true,
        automaticPreamp: Bool = true,
        matchPresetVolume: Bool = true,
        bluetoothMultipointCompatibility: Bool = true,
        releaseOutputAfterSeconds: Double = OutputIdlePolicy.defaultReleaseAfter,
        bypassOnUnknownDevice: Bool = false,
        showMenuBarIcon: Bool = true,
        showMainWindowAtLaunch: Bool = true,
        selectedPresetID: UUID? = BuiltInPresets.Identifier.flat,
        eqEnabled: Bool = true,
        deviceProfiles: [String: DeviceProfile] = [:],
        userPresets: [Preset] = [],
        audioCapturePermissionConfirmed: Bool = false,
        appearance: AppearancePreference = .system,
        manualPreampDB: Double = 0
    ) {
        self.schemaVersion = schemaVersion
        self.launchAtLogin = launchAtLogin
        self.automaticHeadphoneDetection = automaticHeadphoneDetection
        self.usePerDeviceProfiles = usePerDeviceProfiles
        self.restorePreviousPreset = restorePreviousPreset
        self.automaticPreamp = automaticPreamp
        self.matchPresetVolume = matchPresetVolume
        self.bluetoothMultipointCompatibility = bluetoothMultipointCompatibility
        self.releaseOutputAfterSeconds = releaseOutputAfterSeconds
        self.bypassOnUnknownDevice = bypassOnUnknownDevice
        self.showMenuBarIcon = showMenuBarIcon
        self.showMainWindowAtLaunch = showMainWindowAtLaunch
        self.selectedPresetID = selectedPresetID
        self.eqEnabled = eqEnabled
        self.deviceProfiles = deviceProfiles
        self.userPresets = userPresets
        self.audioCapturePermissionConfirmed = audioCapturePermissionConfirmed
        self.appearance = appearance
        self.manualPreampDB = min(max(manualPreampDB.isFinite ? manualPreampDB : 0,
                                      EQConfiguration.preampRange.lowerBound),
                                  EQConfiguration.preampRange.upperBound)
    }

    public static let `default` = AppSettings()

    public var outputIdlePolicy: OutputIdlePolicy {
        OutputIdlePolicy(isEnabled: bluetoothMultipointCompatibility,
                         releaseAfter: releaseOutputAfterSeconds,
                         bluetoothOnly: true)
    }

    // Decoding tolerates a file written by an older build: every key is optional and
    // falls back to the default, so a missing field degrades to a default rather
    // than throwing away the user's whole configuration.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppSettings.default
        func value<T: Decodable>(_ key: CodingKeys, _ fallbackValue: T) -> T {
            // A missing key and an undecodable value both fall back, so a settings
            // file written by an older build degrades field by field instead of
            // discarding the user's whole configuration.
            guard let decoded = try? container.decodeIfPresent(T.self, forKey: key) else {
                return fallbackValue
            }
            return decoded
        }
        schemaVersion = value(.schemaVersion, fallback.schemaVersion)
        launchAtLogin = value(.launchAtLogin, fallback.launchAtLogin)
        automaticHeadphoneDetection = value(.automaticHeadphoneDetection, fallback.automaticHeadphoneDetection)
        usePerDeviceProfiles = value(.usePerDeviceProfiles, fallback.usePerDeviceProfiles)
        restorePreviousPreset = value(.restorePreviousPreset, fallback.restorePreviousPreset)
        automaticPreamp = value(.automaticPreamp, fallback.automaticPreamp)
        matchPresetVolume = value(.matchPresetVolume, fallback.matchPresetVolume)
        bluetoothMultipointCompatibility = value(.bluetoothMultipointCompatibility,
                                                 fallback.bluetoothMultipointCompatibility)
        releaseOutputAfterSeconds = value(.releaseOutputAfterSeconds, fallback.releaseOutputAfterSeconds)
        bypassOnUnknownDevice = value(.bypassOnUnknownDevice, fallback.bypassOnUnknownDevice)
        showMenuBarIcon = value(.showMenuBarIcon, fallback.showMenuBarIcon)
        showMainWindowAtLaunch = value(.showMainWindowAtLaunch, fallback.showMainWindowAtLaunch)
        selectedPresetID = (try? container.decodeIfPresent(UUID.self, forKey: .selectedPresetID)) ?? fallback.selectedPresetID
        eqEnabled = value(.eqEnabled, fallback.eqEnabled)
        deviceProfiles = value(.deviceProfiles, fallback.deviceProfiles)
        userPresets = value(.userPresets, fallback.userPresets)
        audioCapturePermissionConfirmed = value(.audioCapturePermissionConfirmed, fallback.audioCapturePermissionConfirmed)
        appearance = value(.appearance, fallback.appearance)
        let preamp = value(.manualPreampDB, fallback.manualPreampDB)
        manualPreampDB = min(max(preamp.isFinite ? preamp : 0,
                                 EQConfiguration.preampRange.lowerBound),
                             EQConfiguration.preampRange.upperBound)
    }
}
