import SwiftUI

// Adapted from Alma's SectionFold. SwiftUI owns the transition lifetime, including a reversed tap.
enum FoldMotion {
    static let move = Animation.timingCurve(0.77, 0, 0.175, 1, duration: 0.26)
    static let fadeIn = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20).delay(0.06)

    static func toggle(_ id: String, in keys: inout [String]) {
        if keys.contains(id) { keys.removeAll { $0 == id } }
        else { keys.append(id) }
    }
}

struct SectionFold<Content: View>: View {
    let expanded: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 0) {
            if expanded {
                content().transition(reduced ? .identity : .asymmetric(
                    insertion: .opacity.animation(FoldMotion.fadeIn),
                    removal: .opacity.animation(.linear(duration: 0))
                ))
            }
        }.clipped().allowsHitTesting(expanded).accessibilityHidden(!expanded)
            .animation(reduced ? nil : FoldMotion.move, value: expanded)
    }
}

struct FoldHeader: View {
    let title: String
    var icon: String?
    var count: Int?
    let expanded: Bool
    var fullWidth = false
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).ui(13, .medium, Theme.ink2).accessibilityHidden(true) }
                Text(title).ui(12.5, .medium, Theme.ink2)
                if !expanded, let count { Text("\(count)").ui(11.5, .regular, Theme.control) }
                if fullWidth { Spacer(minLength: 4) }
                Image(systemName: "chevron.down").ui(10, .medium, Theme.control)
                    .rotationEffect(.degrees(expanded ? 0 : -90))
                    .animation(reduced ? nil : FoldMotion.move, value: expanded)
            }.frame(minHeight: fullWidth ? 34 : 24).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled()
            .controlLabel(title).accessibilityValue(expanded ? "已展开" : "已折叠")
    }
}
