import SwiftUI

enum HudPalette {
    static let surface = ink(0x0D0E12).opacity(0.94)
    static let elevated = ink(0x15171F)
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

// The panel uses the actual rounded surfaces to pass clicks in empty space to the desktop.
final class HudRegion: NSView {
    var radius: CGFloat = 0
    var bridgeAbove: CGFloat = 0
    private(set) var hitArea = CGMutablePath()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        let path = CGMutablePath()
        path.addRoundedRect(in: bounds, cornerWidth: radius, cornerHeight: radius)
        layer?.shadowPath = path.copy()
        // AppKit coordinates grow upwards. Only the hit area spans the gap, never the shadow.
        if bridgeAbove > 0 {
            path.addRect(CGRect(x: bounds.minX, y: bounds.maxY, width: bounds.width, height: bridgeAbove))
        }
        hitArea = path
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? AgentHudPanel)?.observe(self)
    }
}

struct HudFootprint: NSViewRepresentable {
    let radius: CGFloat
    var elevated = true
    var bridgeAbove: CGFloat = 0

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
        view.bridgeAbove = bridgeAbove
        view.needsLayout = true
    }
}

struct HudSurface: ViewModifier {
    let floating: Bool
    let radius: CGFloat
    var fill = HudPalette.surface
    var bridgeAbove: CGFloat = 0
    var busy = false
    var poster: Double?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        content
            .background(fill, in: shape)
            .overlay { if busy { CapsuleSheen(poster: poster).clipShape(shape) } }
            .background { if floating { HudFootprint(radius: radius, bridgeAbove: bridgeAbove) } }
    }
}

// Each control owns its disabled colors. Only a press changes opacity here.
struct HudPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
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
    var body: some View {
        HStack(spacing: 0) {
            Button(action: state.stopListening) {
                HStack(spacing: 10) {
                    VoiceBars(state: state, listening: true)
                    Text("正在聆听").ui(13, .medium, HudPalette.primary).tracking(0.1)
                }
                .frame(width: state.floating ? 148 : 162, height: state.floating ? 40 : 44)
                .contentShape(Capsule())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("agent-listening")
            ActionButton("", icon: state.windowCapture != nil ? "clock" : "camera",
                         tint: HudPalette.secondary, action: state.attachWindow)
                .accessibilityLabel("截取窗口").help("截取窗口  \(state.recorder.captureBinding.label)")
                .controlID("agent-voice-capture").disabled(state.windowCapture != nil)
            if !state.attachments.isEmpty {
                Text(String(state.attachments.count)).ui(11, .medium, HudPalette.secondary)
            }
        }
        .padding(.trailing, 12)
        .modifier(HudSurface(floating: state.floating, radius: state.floating ? 20 : 22))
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
