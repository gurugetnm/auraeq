import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AuraEQDSP
import AuraEQCore

/// The preset library, grouped by where each preset's numbers came from.
struct PresetsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var navigation: NavigationModel
    @StateObject private var renaming = Box<UUID?>(nil)
    @StateObject private var renameText = Box("")

    private let columns = [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: Theme.Spacing.m)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                PageHeader(title: "Presets",
                           subtitle: "Measured corrections, by-ear listening presets and your own, kept apart.") {
                    HStack(spacing: Theme.Spacing.s) {
                        Menu {
                            Button("AutoEQ or REW Profile…") { importAutoEQ() }
                            Button("AuraEQ Preset…") { importPreset() }
                        } label: {
                            Label("Import", systemImage: "square.and.arrow.down")
                        }
                        .fixedSize()
                        .help("Import a preset file")
                    }
                    .controlSize(.regular)
                }

                section(.measurementBased,
                        caption: "From published measurements against a target curve. Values are never edited in place.")
                section(.subjective,
                        caption: "Tuned by ear for a kind of music or a situation. Not measurements.")
                section(.user,
                        caption: "Presets you created, edited, duplicated or imported.")
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.l)
        }
        .sheet(isPresented: Binding(get: { renaming.value != nil }, set: { if !$0 { renaming.value = nil } })) {
            NameSheet(title: "Rename Preset", actionTitle: "Rename", text: renameText) { newName in
                if let id = renaming.value { model.renamePreset(id: id, to: newName) }
            } onClose: {
                renaming.value = nil
            }
        }
    }

    @ViewBuilder
    private func section(_ provenance: PresetProvenance, caption: String) -> some View {
        let presets = model.library.presets(withProvenance: provenance)
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text(title(provenance))
                    .font(Theme.Typeface.sectionTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("\(presets.count)")
                    .font(Theme.Typeface.value)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
            }
            Text(caption)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textSecondary)
            if presets.isEmpty {
                Text("None yet. Duplicate a preset, use Save As… in the inspector, or import a file.")
                    .font(Theme.Typeface.callout)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.vertical, Theme.Spacing.m)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.m) {
                    ForEach(presets) { preset in
                        PresetCard(
                            preset: preset,
                            isSelected: preset.id == model.selectedPreset.id,
                            isOffered: model.isOffered(preset),
                            onApply: { model.select(presetID: preset.id) },
                            onEdit: {
                                model.select(presetID: preset.id)
                                navigation.page = .equalizer
                            },
                            onDuplicate: { model.duplicatePreset(id: preset.id) },
                            onRename: {
                                renameText.value = preset.name
                                renaming.value = preset.id
                            },
                            onExport: { asText in export(preset, asText: asText) },
                            onDelete: { confirmDelete(preset) }
                        )
                    }
                }
            }
        }
    }

    private func title(_ provenance: PresetProvenance) -> String {
        switch provenance {
        case .measurementBased: return "Measurement-based"
        case .subjective: return "Listening presets"
        case .user: return "Your presets"
        }
    }

    // MARK: Files

    private func importAutoEQ() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose an AutoEQ or REW profile (ParametricEQ, FixedBandEQ or GraphicEQ)."
        if panel.runModal() == .OK, let url = panel.url { model.importAutoEQProfile(from: url) }
    }

    private func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { model.importPresetFile(from: url) }
    }

    private func export(_ preset: Preset, asText: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = asText ? [.plainText] : [.json]
        panel.nameFieldStringValue = preset.name + (asText ? ".txt" : ".json")
        if panel.runModal() == .OK, let url = panel.url { model.exportPreset(id: preset.id, to: url) }
    }

    private func confirmDelete(_ preset: Preset) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(preset.name)”?"
        alert.informativeText = "This removes the preset from AuraEQ. Devices that remembered it fall back to their default. This cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { model.deletePreset(id: preset.id) }
    }
}

struct PresetCard: View {
    let preset: Preset
    let isSelected: Bool
    let isOffered: Bool
    var onApply: () -> Void
    var onEdit: () -> Void
    var onDuplicate: () -> Void
    var onRename: () -> Void
    var onExport: (Bool) -> Void
    var onDelete: () -> Void

    @StateObject private var hovering = Box(false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(preset.name)
                        .font(Theme.Typeface.callout.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        ProvenanceBadge(provenance: preset.provenance)
                        if let key = preset.headphoneModelKey, let name = HeadphoneMatcher.modelName(forModelKey: key) {
                            Badge(text: name.replacingOccurrences(of: "Sony ", with: ""), symbol: "headphones")
                        }
                    }
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Current preset")
                }
                Menu {
                    Button("Apply", action: onApply).disabled(!isOffered)
                    Button("Edit in Equalizer", action: onEdit).disabled(!isOffered)
                    Button("Duplicate", action: onDuplicate)
                    Button("Rename…", action: onRename).disabled(preset.isBuiltIn)
                    Divider()
                    Button("Export as AuraEQ Preset…") { onExport(false) }
                    Button("Export as AutoEQ Text…") { onExport(true) }
                    Divider()
                    Button("Delete…", role: .destructive, action: onDelete).disabled(preset.isBuiltIn)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Preset actions")
                .accessibilityLabel("Actions for \(preset.name)")
            }

            MiniResponseView(configuration: preset.configuration)
                .frame(height: 54)
                .padding(.vertical, 4)
                .background(Theme.wellBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.small))

            Text(isOffered ? summary : "Only for the headphone it was made for.")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .padding(Theme.Spacing.m)
        .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium)
            .strokeBorder(isSelected ? Theme.accent : (hovering.value ? Theme.textTertiary.opacity(0.5) : Theme.border),
                          lineWidth: isSelected ? 1.5 : 1))
        .opacity(isOffered ? 1 : 0.6)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .onHover { inside in withAnimation(Motion.standard(reduceMotion)) { hovering.value = inside } }
        .onTapGesture(count: 2) { if isOffered { onEdit() } }
        .onTapGesture { if isOffered { onApply() } }
        .contextMenu {
            Button("Apply", action: onApply).disabled(!isOffered)
            Button("Duplicate", action: onDuplicate)
            Button("Rename…", action: onRename).disabled(preset.isBuiltIn)
            Button("Delete…", role: .destructive, action: onDelete).disabled(preset.isBuiltIn)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(preset.name), \(preset.provenance.displayName)\(isSelected ? ", current" : "")")
        .accessibilityAction { if isOffered { onApply() } }
        .accessibilityAction(named: "Edit in Equalizer", onEdit)
        .help(preset.notes.isEmpty ? preset.provenance.explanation : preset.notes)
    }

    private var summary: String {
        let configuration = preset.configuration
        let bands = configuration.graphicGainsDB.filter { abs($0) > 0.001 }.count
        let filters = configuration.parametricFilters.count
        if bands == 0 && filters == 0 { return "Flat: no filtering" }
        var parts: [String] = []
        if bands > 0 { parts.append("\(bands) band\(bands == 1 ? "" : "s")") }
        if filters > 0 { parts.append("\(filters) filter\(filters == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}
