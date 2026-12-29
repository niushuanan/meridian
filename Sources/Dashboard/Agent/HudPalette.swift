import SwiftUI
import Instrument
import MenuPanel

enum HudPalette {
    static let surface = ink(0x0D0E12).opacity(0.94)
    static let elevated = ink(0x13141A).opacity(0.98)
    static let hover = ink(0x1D1F28)
    static let selected = ink(0x252836)
    static let rim = Color.white.opacity(0.13)
    static let primary = ink(0xF5F6FA)
    static let secondary = ink(0xD2D5E0)
    static let detail = ink(0xB8BCCB)
    static let muted = ink(0x9CA0AE)
    static let faint = ink(0x6C707E)
    static let accent = ink(0x647BEE)
    static let soft = ink(0x8A9CF5)
    static let deep = ink(0x4F65DB)
    static let success = ink(0x6EC99E)
    static let warning = ink(0xE8B268)

    private static func ink(_ value: Int) -> Color { Color(nsColor: NSColor(rgb: value)) }
}

struct ClientMark: View {
    let client: WorkClient

    var body: some View {
        BrandSymbol(brand: client == .codex ? .codex : .antigravity).frame(width: 16, height: 16)
    }
}

// The panel uses the actual rounded surfaces to pass clicks in empty space to the desktop.
final class HudRegion: NSView {
    var radius: CGFloat = 0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? AgentHudPanel)?.observe(self)
    }
}

struct HudFootprint: NSViewRepresentable {
    let radius: CGFloat
    var elevated = true

    func makeNSView(context: Context) -> HudRegion {
        let view = HudRegion()
        view.wantsLayer = true
        if elevated, let layer = view.layer {
            layer.masksToBounds = false
            layer.shadowColor = NSColor(rgb: 0x05060A).cgColor
            layer.shadowOpacity = 0.24
            layer.shadowRadius = 20
            layer.shadowOffset = CGSize(width: 0, height: -8)
        }
        return view
    }

    func updateNSView(_ view: HudRegion, context: Context) {
        view.radius = radius
        view.needsLayout = true
    }
}

struct HudSurface: ViewModifier {
    let floating: Bool
    let radius: CGFloat
    var fill = HudPalette.surface
    var edge = HudPalette.rim
    var busy = false
    var active = false
    @State private var glint = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        // Match the panel's circular hit path, including the full semicircles on a short capsule.
        let outline = RoundedRectangle(cornerRadius: radius, style: .circular)
        content
            .background(fill, in: outline)
            .overlay {
                outline.strokeBorder(active ? HudPalette.accent.opacity(0.7) : glint ? HudPalette.soft.opacity(0.48) : edge,
                                     lineWidth: active ? 1 : Theme.pixel)
                    .animation(reduced ? nil : .easeOut(duration: glint ? 0.06 : 0.42), value: glint)
                    .allowsHitTesting(false)
            }
            .background { if floating { HudFootprint(radius: radius) } }
            .scaleEffect(reduced ? 1 : busy ? 0.965 : glint ? 1.018 : 1)
            .animation(reduced ? nil : .spring(duration: 0.34, bounce: 0.38), value: glint)
            .task(id: glint) {
                if !busy && glint {
                    do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
                    glint = false
                }
            }
            .onChange(of: busy) { _, loading in if !loading { glint = true } }
    }
}

struct EdgeFade: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { box in
            content.fixedSize(horizontal: true, vertical: false)
                .frame(width: box.size.width, height: box.size.height, alignment: .leading).clipped()
                .mask {
                    LinearGradient(colors: [.white, .clear], startPoint: .init(x: max(0, 1 - 18 / max(1, box.size.width)), y: 0.5),
                                   endPoint: .trailing)
                }
        }
    }
}

struct VoicePulse: View {
    let state: AgentState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Button(action: state.stopListening) {
            HStack(spacing: 10) {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: reduced || state.poster != nil)) { tick in
                    let time = state.poster ?? (reduced ? 0 : tick.date.timeIntervalSinceReferenceDate)
                    let energy = state.rms
                    Canvas { ctx, size in
                        let gradient = Gradient(colors: [HudPalette.soft, HudPalette.accent])
                        let paint = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero,
                                                                          endPoint: CGPoint(x: 0, y: size.height))
                        for i in 0..<5 {
                            let weight = [0.34, 0.78, 1.0, 0.73, 0.43][i]
                            let wave = 0.5 + 0.5 * sin(time * (3 + energy * 8) + Double(i) * 1.3)
                            let h = 4 + min(12, 2.4 * wave + weight * energy * (11 + 5 * wave))
                            let rect = CGRect(x: 0.6 + Double(i) * 5.6, y: (size.height - h) / 2, width: 2.4, height: h)
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: paint)
                        }
                    }.frame(width: 26, height: 18)
                }
                Text("正在聆听").ui(13, .medium, HudPalette.primary).tracking(0.1)
            }
            .frame(width: state.floating ? 148 : 162, height: state.floating ? 40 : 44)
            .modifier(HudSurface(floating: state.floating, radius: state.floating ? 20 : 22))
            .contentShape(Capsule())
        }.buttonStyle(.plain).focusEffectDisabled().controlID("agent-listening")
        .overlay(alignment: .bottom) {
            if !state.recorder.available {
                Button("启用全局快捷键") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .ui(12, .medium, HudPalette.deep).buttonStyle(.plain).focusEffectDisabled()
                .offset(y: 26)
            }
        }
    }
}

struct BusyLine: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var spin = false

    var body: some View {
        HStack(spacing: 9) {
            Canvas { ctx, size in
                var arc = Path()
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                arc.addArc(center: center, radius: 6, startAngle: .zero, endAngle: .degrees(200), clockwise: false)
                let glow = Gradient(colors: [HudPalette.accent.opacity(0.1), HudPalette.soft, HudPalette.accent])
                ctx.stroke(arc, with: .conicGradient(glow, center: center), style: .init(lineWidth: 1.5, lineCap: .round))
            }
            .frame(width: 14, height: 14).rotationEffect(.degrees(spin ? 360 : 0))
            Text(text).ui(12.5, .medium, HudPalette.muted)
            Spacer()
            Capsule().fill(Color.white.opacity(spin ? 0.12 : 0.06)).frame(width: 44, height: 6)
        }
        .onAppear { if !reduced { withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) { spin = true } } }
    }
}
