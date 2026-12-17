import SwiftUI
import AuraEQDSP

/// Meter readings, kept apart from `AppModel` on purpose.
///
/// Measured on 2026-12-17: while the meters lived on `AppModel`, polling them at
/// 20 Hz republished the whole model, so SwiftUI rebuilt the entire window — the
/// response graph and all ten sliders — twenty times a second. The app sat at
/// 60–68 % CPU on an M5 with the window open, almost all of it on the main thread
/// and almost none of it in the DSP. Only the views that draw a meter observe this
/// object, so a poll redraws two bars and a lamp and nothing else.
@MainActor
final class MeterModel: ObservableObject {
    @Published private(set) var input: LevelReading = .silent
    @Published private(set) var output: LevelReading = .silent
    @Published private(set) var isClipping = false

    private var clipClearTask: Task<Void, Never>?

    func update(input newInput: LevelReading, output newOutput: LevelReading) {
        // Assign only on change: an unchanged @Published write still notifies.
        if newInput != input { input = newInput }
        if newOutput != output { output = newOutput }
    }

    func clear() {
        update(input: .silent, output: .silent)
    }

    func flashClip() {
        if !isClipping { isClipping = true }
        clipClearTask?.cancel()
        clipClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self.isClipping = false }
        }
    }
}
