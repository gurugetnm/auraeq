import SwiftUI
import AuraEQDSP
import AuraEQCore
import AuraEQAudio

/// Window-level interface state that does not belong in settings.
@MainActor
final class NavigationModel: ObservableObject {
    static let shared = NavigationModel()

    enum Page: String, CaseIterable, Identifiable {
        case equalizer, presets, devices, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .equalizer: return "Equalizer"
            case .presets: return "Presets"
            case .devices: return "Audio Devices"
            case .settings: return "Settings"
            }
        }

        var symbol: String {
            switch self {
            case .equalizer: return "slider.vertical.3"
            case .presets: return "square.grid.2x2"
            case .devices: return "hifispeaker.2"
            case .settings: return "gearshape"
            }
        }
    }

    /// Which editor sits under the graph. Both layers are always applied; this
    /// only chooses which one is being edited.
    enum EditorMode: String, CaseIterable, Identifiable {
        case graphic, parametric
        var id: String { rawValue }
        var title: String { self == .graphic ? "Graphic" : "Parametric" }
    }

    @Published var page: Page = .equalizer
    @Published var editorMode: EditorMode = .graphic
    @Published var showInspector = true
    @Published var settingsTab: SettingsTab = .general
    /// The parametric filter last touched, so the graph and the list agree.
    @Published var selectedFilterID: UUID?
}

struct MainWindowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model, navigation: navigation)
                .navigationSplitViewColumnWidth(min: 190, ideal: Theme.Layout.sidebarWidth, max: 260)
        } detail: {
            detail
                .frame(minWidth: Theme.Layout.minimumContentWidth, maxWidth: .infinity,
                       maxHeight: .infinity)
                .background(Theme.windowBackground)
                .inspector(isPresented: Binding(
                    get: { navigation.showInspector && navigation.page != .settings },
                    // Settings hides the inspector without forgetting that it was shown.
                    set: { if navigation.page != .settings { navigation.showInspector = $0 } }
                )) {
                    InspectorView(model: model, navigation: navigation)
                        .inspectorColumnWidth(min: 270, ideal: Theme.Layout.inspectorWidth, max: 340)
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        if navigation.page != .settings {
                            Button {
                                navigation.showInspector.toggle()
                            } label: {
                                Label("Inspector", systemImage: "sidebar.right")
                            }
                            .help(navigation.showInspector ? "Hide the inspector (⌥⌘I)" : "Show the inspector (⌥⌘I)")
                        }
                    }
                }
        }
        .navigationTitle(navigation.page.title)
        .frame(minWidth: 1_040, minHeight: 660)
        .tint(Theme.accent)
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.page {
        case .equalizer: EqualizerPage(model: model, navigation: navigation)
        case .presets: PresetsPage(model: model, navigation: navigation)
        case .devices: DevicesPage(model: model)
        case .settings: SettingsPage(model: model, navigation: navigation)
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List(selection: Binding<NavigationModel.Page?>(
            get: { navigation.page },
            set: { page in
                guard let page else { return }
                withAnimation(Motion.standard(reduceMotion)) { navigation.page = page }
            }
        )) {
            Section {
                ForEach(NavigationModel.Page.allCases) { page in
                    Label(page.title, systemImage: page.symbol)
                        .font(Theme.Typeface.body)
                        .tag(page)
                        .accessibilityHint("Shows the \(page.title) page")
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebarBackground)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Wordmark()
                Spacer()
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.m)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarDeviceCard(model: model)
                .padding(Theme.Spacing.m)
        }
    }
}

/// The connected output, at the foot of the sidebar. Every line is read from
/// Core Audio or from the engine; nothing is assumed about the hardware.
struct SidebarDeviceCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let device = model.deviceState.device
        let status = model.engineStatus
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: device?.transport.symbolName ?? "speaker.slash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(device == nil ? Theme.textTertiary : Theme.accent)
                    .frame(width: 26, height: 26)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.deviceState.displayName)
                        .font(Theme.Typeface.callout.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(connectionLine)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                StatusDot(tone: status.tone, size: 6)
                Text(status.title)
                    .font(Theme.Typeface.caption.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            if let profile = profileLine {
                HStack(spacing: 4) {
                    Image(systemName: profile.symbol).font(.system(size: 9, weight: .semibold))
                    Text(profile.text).lineLimit(1)
                }
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).strokeBorder(Theme.border))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Output: \(model.deviceState.displayName). \(connectionLine). \(status.title).")
    }

    private var connectionLine: String {
        guard let device = model.deviceState.device else { return "Not connected" }
        let rate = model.tapSampleRate ?? device.nominalSampleRate
        return "\(device.transport.displayName) · \(String(format: "%.1f kHz", rate / 1_000))"
    }

    private var profileLine: (text: String, symbol: String)? {
        if let key = model.deviceState.recognisedModelKey,
           let name = HeadphoneMatcher.modelName(forModelKey: key) {
            return (model.deviceState.modelWasSetManually ? "\(name) (set by hand)" : name,
                    "checkmark.seal.fill")
        }
        if let presetID = model.currentDeviceProfile?.presetID,
           let preset = model.library.preset(id: presetID) {
            return ("Profile: \(preset.name)", "person.crop.circle")
        }
        return nil
    }
}

// MARK: - Page scaffold

/// Title row shared by every page.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.Typeface.pageTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Typeface.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Theme.Spacing.m)
            trailing
        }
    }
}
