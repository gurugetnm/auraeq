import SwiftUI
import AppKit
import AuraEQCore
import AuraEQAudio

/// The states that replace the equaliser workspace. Each comes from something
/// the app observed (`EngineStatus`), never from a guess.
enum StatusScreenKind: Equatable {
    case permission(verifying: Bool, blocked: Bool)
    case noOutputDevice
    case engineUnavailable(reason: String?)

    init?(_ kind: EngineStatus.Kind) {
        switch kind {
        case .needsPermission: self = .permission(verifying: false, blocked: false)
        case .verifyingCapture: self = .permission(verifying: true, blocked: false)
        case .captureBlocked: self = .permission(verifying: false, blocked: true)
        case .noOutputDevice: self = .noOutputDevice
        case .failed(let reason): self = .engineUnavailable(reason: reason)
        case .stopped: self = .engineUnavailable(reason: nil)
        case .starting, .recovering, .standby, .equalizing, .bypassed: return nil
        }
    }
}

struct StatusScreen: View {
    @ObservedObject var model: AppModel
    let kind: StatusScreenKind

    var body: some View {
        switch kind {
        case .permission(let verifying, let blocked):
            PermissionScreen(model: model, verifying: verifying || model.captureCheckInProgress,
                             blocked: blocked)
        case .noOutputDevice:
            StatusScreenLayout(
                symbol: "speaker.slash",
                tint: Theme.warning,
                title: "No audio output",
                message: "macOS reports no output device, so there is nothing for AuraEQ to equalize. "
                    + "Your settings are kept and AuraEQ picks up again as soon as an output appears.",
                steps: [
                    "Turn on or reconnect your headphones. For Bluetooth, open the case or switch them on near the Mac.",
                    "Or choose an output in Control Center or System Settings › Sound.",
                ]
            ) {
                Button("Open Sound Settings") {
                    openSettings("x-apple.systempreferences:com.apple.Sound-Settings.extension")
                }
                .buttonStyle(.borderedProminent)
                Button("Refresh Devices") { model.refreshDevices() }
            }
        case .engineUnavailable(let reason):
            StatusScreenLayout(
                symbol: "exclamationmark.octagon",
                tint: Theme.error,
                title: "Audio engine unavailable",
                message: (reason.map { "The audio engine stopped: \($0)" }
                          ?? "The audio engine is not running.")
                    + " Your audio is playing normally without AuraEQ: nothing is muted while the engine is down.",
                steps: [
                    "Restart the engine below. AuraEQ rebuilds its tap for the current output.",
                    "If it fails again, switch the output away and back in Control Center, then restart.",
                    "Settings › Advanced shows what the engine last reported.",
                ]
            ) {
                Button("Restart Audio Engine") {
                    model.stopEngine()
                    model.startEngine()
                }
                .buttonStyle(.borderedProminent)
                Button("Show Diagnostics") {
                    NavigationModel.shared.settingsTab = .advanced
                    NavigationModel.shared.page = .settings
                }
            }
        }
    }

    private func openSettings(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}

/// The audio capture permission and verification flow.
///
/// AuraEQ will not mute the output until it has seen real audio arrive through
/// an unmuted tap: without the permission macOS reports no error and simply
/// never delivers audio, and muting on top of that is a silent Mac.
struct PermissionScreen: View {
    @ObservedObject var model: AppModel
    let verifying: Bool
    let blocked: Bool

    var body: some View {
        StatusScreenLayout(
            symbol: blocked ? "waveform.badge.exclamationmark" : "waveform.badge.mic",
            tint: blocked ? Theme.warning : Theme.accent,
            title: blocked ? "AuraEQ can't hear system audio" : "Allow AuraEQ to process system audio",
            message: blocked
                ? "Audio is playing on this Mac but none of it reaches AuraEQ. That is what a missing or "
                    + "revoked System Audio Recording permission looks like. AuraEQ has stopped muting, so "
                    + "you hear your audio unprocessed."
                : "To equalize what your apps play, macOS has to let AuraEQ read the system audio stream. "
                    + "The permission is called System Audio Recording. AuraEQ never records or sends audio "
                    + "anywhere: it filters each buffer and hands it straight back to your output.",
            steps: [
                "Play something audible: a track, a video, anything.",
                "Click Run Audio Check. Your audio keeps playing; the check does not mute anything.",
                "If macOS asks, allow AuraEQ. If it does not ask, open Privacy & Security › Screen & System Audio "
                    + "Recording, allow AuraEQ under System Audio Recording, then run the check again.",
            ]
        ) {
            Button {
                model.runCaptureCheck()
            } label: {
                if verifying {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Listening…")
                    }
                } else {
                    Text("Run Audio Check")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(verifying)
            .keyboardShortcut(.defaultAction)

            Button("Open Privacy & Security") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                    NSWorkspace.shared.open(url)
                }
            }
        } footer: {
            if let result = model.captureCheckResult, !verifying {
                Notice(text: message(for: result), kind: isGood(result) ? .info : .warning,
                       symbol: isGood(result) ? "checkmark.circle" : "exclamationmark.triangle")
            }
        }
    }

    private func isGood(_ result: AudioEngine.CaptureCheck) -> Bool {
        if case .audioCaptured = result { return true }
        return false
    }

    private func message(for result: AudioEngine.CaptureCheck) -> String {
        switch result {
        case .audioCaptured:
            return "Audio arrived through the tap. AuraEQ is ready."
        case .workingButNothingPlaying:
            return "The audio callback ran, but nothing audible was playing, so AuraEQ could not confirm "
                + "capture end to end. Play something and run the check again."
        case .blockedByPermission:
            return "The audio callback never ran. macOS gives no error when the permission is missing; it "
                + "simply never delivers audio. Grant the permission, then run the check again."
        case .couldNotStart(let failure):
            return failure.localizedDescription
        }
    }
}

/// The shared layout for full-page status screens.
struct StatusScreenLayout<Actions: View, Footer: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    let steps: [String]
    @ViewBuilder var actions: Actions
    @ViewBuilder var footer: Footer

    init(symbol: String, tint: Color, title: String, message: String, steps: [String],
         @ViewBuilder actions: () -> Actions,
         @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.message = message
        self.steps = steps
        self.actions = actions()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 56, height: 56)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.large))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(Theme.Typeface.body)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                        Text("\(index + 1)")
                            .font(Theme.Typeface.micro.monospacedDigit())
                            .foregroundStyle(Theme.accent)
                            .frame(width: 20, height: 20)
                            .background(Theme.accentSoft, in: Circle())
                        Text(step)
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large).strokeBorder(Theme.border))

            HStack(spacing: Theme.Spacing.m) { actions }
                .controlSize(.large)

            footer
        }
        .frame(maxWidth: 560, alignment: .leading)
    }
}
