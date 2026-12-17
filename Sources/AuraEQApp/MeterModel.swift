import SwiftUI

/// The clip lamp's state, kept apart from `AppModel` so lighting it redraws the
/// lamp and nothing else. The level bars do not go through SwiftUI at all; see
/// `MeterLayerView`.
@MainActor
final class MeterModel: ObservableObject {
    @Published private(set) var isClipping = false

    private var clipClearTask: Task<Void, Never>?

    func flashClip() {
        if !isClipping { isClipping = true }
        clipClearTask?.cancel()
        clipClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self.isClipping = false }
        }
    }
}
