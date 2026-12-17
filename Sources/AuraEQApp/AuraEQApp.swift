import SwiftUI
import AppKit
import AuraEQCore

@main
struct AuraEQApp: App {
    /// One model for the process, owned outside the view tree so the engine can be
    /// started from `applicationDidFinishLaunching` whether or not a window opens.
    /// Starting it from a window's `onAppear` meant a login launch with the window
    /// suppressed never equalised at all.
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var navigation = NavigationModel.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("AuraEQ", id: "main") {
            MainWindowView(model: model, navigation: navigation)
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
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1_240, height: 820)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { AuraEQCommands(model: model, navigation: navigation) }

        MenuBarExtra {
            MenuBarPopover(model: model)
        } label: {
            // The icon tells the truth about whether audio is being processed:
            // full strength only while equalizing.
            Image(nsImage: MenuBarIcon.image(active: model.engineStatus.kind == .equalizing))
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model, navigation: navigation)
        }
    }
}

/// Menu bar commands and their keyboard shortcuts.
struct AuraEQCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            ForEach(Array(NavigationModel.Page.allCases.enumerated()), id: \.element) { index, page in
                Button(page.title) { navigation.page = page }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
            Button(navigation.showInspector ? "Hide Inspector" : "Show Inspector") {
                navigation.showInspector.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }
        CommandMenu("Equalizer") {
            let unlocked = model.engineStatus.isEqualizerUnlocked
            Button(model.settings.eqEnabled ? "Turn Equalizer Off" : "Turn Equalizer On") {
                model.setEQEnabled(!model.settings.eqEnabled)
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(!unlocked || !model.engineState.isActive)

            Button("Switch A/B") { model.toggleAB() }
                .keyboardShortcut("'", modifiers: .command)
                .disabled(!unlocked)

            Divider()

            Button("Graphic Editor") { navigation.page = .equalizer; navigation.editorMode = .graphic }
                .keyboardShortcut("g", modifiers: [.command, .option])
            Button("Parametric Editor") { navigation.page = .equalizer; navigation.editorMode = .parametric }
                .keyboardShortcut("p", modifiers: [.command, .option])

            Divider()

            Button("Reset Bands") { model.resetGraphicBands() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!unlocked || !model.settings.eqEnabled)
            Button("Reset Preset") { model.revertSelectedPreset() }
                .disabled(!unlocked || model.selectedPresetSource == nil)
        }
    }
}

/// Needed for two things SwiftUI's `App` cannot express: tearing the engine down
/// before the process exits, and keeping the app alive when its window is closed.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set when this process found an older AuraEQ already running and is leaving
    /// without touching audio or settings.
    private var isDuplicate = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // One AuraEQ at a time. A second instance would build a second muting tap
        // that captures the first one's output. Runs before any HAL call.
        let me = NSRunningApplication.current
        let others = NSRunningApplication
            .runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        // The older instance wins, so two simultaneous launches cannot both leave.
        if let older = others.first(where: {
            ($0.launchDate ?? .distantPast) < (me.launchDate ?? .distantFuture)
        }) {
            isDuplicate = true
            older.activate()
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let model = AppModel.shared
            model.start()
            if !model.settings.showMainWindowAtLaunch {
                // The Window scene opens itself at launch; close it when the user
                // asked for a menu-bar-only start. Equalising is unaffected.
                DispatchQueue.main.async {
                    for window in NSApp.windows
                    where window.identifier?.rawValue.hasPrefix("main") == true {
                        window.close()
                    }
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // AuraEQ is meant to run in the background from the menu bar, so closing
        // the window should not stop equalising.
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !isDuplicate else { return }
        MainActor.assumeIsolated {
            AppModel.shared.shutDown()
        }
    }
}
