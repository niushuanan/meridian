import SwiftUI
import Instrument
import MenuPanel

extension View {
    // AppKit can cache the last hover handler after removal. Keep only its binding, never a page or its actions.
    func onHover(_ hovered: Binding<Bool>) -> some View {
        onHover { hovered.wrappedValue = $0 }
    }
}

struct ActionButton: View {
    enum Kind { case primary, outline, ghost, icon, remove }
    let title: String
    var icon: String?
    var brand: BrandLogos?
    var navIcon: NavIcon?
    var trailingIcon: String?
    var kind: Kind = .ghost
    var tint: Color?
    var height: CGFloat = 28
    var radius: CGFloat?
    let spinning: Bool
    let action: () -> Void
    @State private var spinTrigger = 0
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, icon: String? = nil, brand: BrandLogos? = nil,
         navIcon: NavIcon? = nil, trailingIcon: String? = nil, kind: Kind = .ghost,
         tint: Color? = nil, height: CGFloat = 28, radius: CGFloat? = nil, spinning: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.brand = brand
        self.navIcon = navIcon
        self.trailingIcon = trailingIcon
        self.kind = title.isEmpty && kind == .ghost ? .icon : kind
        self.tint = tint
        self.height = height
        self.radius = radius
        self.spinning = spinning
        self.action = action
    }

    private var background: Color {
        if kind == .primary { return tint ?? (hover || brand != nil ? Theme.ink : Theme.graphite) }
        if hover && enabled { return Theme.pill }
        return kind == .outline ? Theme.canvas : .clear
    }

    var body: some View {
        let corner: CGFloat = radius ?? (kind == .icon ? Theme.rowRadius : Theme.segRadius)
        let hot = hover && enabled
        let foreground = tint ?? (kind == .remove && hot ? Theme.failed : kind == .outline || hot ? Theme.ink : Theme.control)
        let edge = kind == .outline ? Theme.line : hot ? Theme.failed : tint?.opacity(0.28) ?? Theme.lineSoft
        let side: CGFloat? = kind == .icon ? 26 : title.isEmpty ? height : nil
        let horizontal: CGFloat = side != nil ? 0 : kind == .ghost ? 7 : height >= 30 ? 13 : 10
        Button {
            if icon == "arrow.clockwise" && !spinning { spinTrigger += 1 }
            action()
        } label: {
            HStack(spacing: 5) {
                if let brand { BrandSymbol(brand: brand).frame(width: 15, height: 15) }
                if let navIcon { navIcon.frame(width: 16, height: 16) }
                if let icon {
                    if icon == "arrow.clockwise" {
                        SpinningGlyph(name: icon, active: spinning, trigger: spinTrigger)
                            .font(.system(size: 12, weight: .medium))
                    } else { Image(systemName: icon).font(.system(size: 12, weight: .medium)) }
                }
                if !title.isEmpty { Text(title) }
                if let trailingIcon { Image(systemName: trailingIcon).font(.system(size: 11, weight: .medium)) }
            }.ui(height >= 30 ? 12.5 : 12, .medium, kind == .primary ? Theme.canvas : foreground).fixedSize()
                .padding(.horizontal, horizontal)
                .frame(width: side, height: side ?? height)
                .insetWell(radius: corner, color: background)
                .overlay { if kind == .outline || kind == .remove { Color.clear.hairline(radius: corner, color: edge) } }
                .contentShape(Rectangle())
        }.buttonStyle(ActionPress()).focusEffectDisabled().onHover($hover)
            .controlLabel(title)
    }

    private struct ActionPress: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) var reduced
        @Environment(\.isEnabled) var enabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(enabled ? 1 : 0.5)
                .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
                .animation(reduced ? nil : .spring(duration: 0.2, bounce: 0.2), value: configuration.isPressed)
        }
    }
}

struct ToggleSwitch: View {
    let title: String
    @Binding var value: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Button { value.toggle() } label: {
            HStack {
                Text(title).ui(12.5, .medium)
                Spacer()
                Capsule().fill(value ? Theme.ink : Theme.switchOff).frame(width: 32, height: 18)
                    .overlay(alignment: value ? .trailing : .leading) {
                        Capsule().fill(Theme.canvas).frame(width: 14, height: 14).padding(2)
                    }.animation(reduced ? nil : .easeOut(duration: 0.16), value: value)
            }.frame(height: Theme.rowHeight).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().controlLabel(title).accessibilityValue(value ? "已开启" : "已关闭")
    }
}
