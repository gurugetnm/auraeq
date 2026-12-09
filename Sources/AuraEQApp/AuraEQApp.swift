import SwiftUI
import AppKit
import AuraEQCore

@main
struct AuraEQApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("AuraEQ", id: "main") {
            MainWindowView(model: model)
                .onAppear {
                    appDelegate.model = model
                    model.start()
                }
                .alert(
                    "AuraEQ",
                    isPresented: Binding(
                        get: { model.alertMessage != nil },
                        set: { if !$0 { model.alertMessage = nil } }
                    )
                ) {
                    Button("OK") { model.alertMessage = nil }
                } message: {
                    Text(model.alertMessage ?? "")
                }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 720, height: 760)

        MenuBarExtra {
            MenuBarContentView(model: model)
        } label: {
            // The icon reflects state, so the menu bar tells the truth about
            // whether audio is being processed without having to be opened.
            Image(systemName: model.engineState == .running
                  ? "slider.horizontal.3"
                  : "slider.horizontal.below.rectangle")
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

/// Needed for two things SwiftUI's `App` cannot express: tearing the engine down
/// before the process exits, and keeping the app alive when its window is closed.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // AuraEQ is meant to run in the background from the menu bar, so closing
        // the window should not stop equalising.
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            model?.shutDown()
        }
    }
}

/// The menu bar menu.
struct MenuBarContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Current device, as a fact rather than a control.
        Text(model.deviceState.displayName)
        if let key = model.deviceState.recognisedModelKey,
           let name = HeadphoneMatcher.modelName(forModelKey: key) {
            Text("Recognised: \(name)")
        }
        Text(stateDescription)

        Divider()

        Toggle("Equaliser", isOn: Binding(
            get: { model.settings.eqEnabled },
            set: { model.setEQEnabled($0) }
        ))
        .disabled(!model.engineState.isActive)

        Divider()

        ForEach(model.offeredPresets) { preset in
            Button {
                model.select(presetID: preset.id)
            } label: {
                if preset.id == model.selectedPreset.id {
                    Label(preset.name, systemImage: "checkmark")
                } else {
                    Text(preset.name)
                }
            }
        }

        Divider()

        Button("Open AuraEQ") {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit AuraEQ") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var stateDescription: String {
        switch model.engineState {
        case .stopped: return "Not processing audio"
        case .starting: return "Starting…"
        case .running: return "Equalising"
        case .bypassed: return "Bypassed"
        case .failed(let reason): return "Stopped: \(reason)"
        }
    }
}
