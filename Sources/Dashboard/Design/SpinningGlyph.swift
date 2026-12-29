import SwiftUI

struct SpinningGlyph: View {
    let name: String
    let active: Bool
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var rotation = GlyphRotation()

    var body: some View {
        Image(systemName: name)
            .rotationEffect(.degrees(reduced ? 0 : rotation.angle))
            .onAppear { rotation.update(active, reduced: reduced) }
            .onChange(of: active) { rotation.update(active, reduced: reduced) }
            .onChange(of: trigger) { old, new in
                rotation.update(active, clicks: new - old, reduced: reduced)
            }
            .onChange(of: reduced) { rotation.update(active, reduced: reduced) }
            .onDisappear { rotation.cancel() }
    }
}

// The task reads live state, not the value of a previous SwiftUI view.
@MainActor @Observable final class GlyphRotation {
    private(set) var angle = 0.0
    @ObservationIgnored private(set) var loop: Task<Void, Never>?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var pending = 0

    func update(_ running: Bool, clicks: Int = 0, reduced: Bool) {
        if reduced { cancel(); return }
        active = running
        pending += clicks
        guard loop == nil, active || pending > 0 else { return }
        loop = Task {
            repeat {
                guard !Task.isCancelled else { return }
                if pending > 0 { pending -= 1 }
                withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.50)) { angle += 360 }
                try? await Task.sleep(for: .milliseconds(500))
            } while !Task.isCancelled && (active || pending > 0)
            if !Task.isCancelled { loop = nil }
        }
    }

    func cancel() {
        loop?.cancel()
        loop = nil
        pending = 0
        active = false
    }
}
