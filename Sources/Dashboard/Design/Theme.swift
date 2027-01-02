import SwiftUI
import MenuPanel

// Alma light palette and Magpie desktop geometry. AppKit owns the sRGB values.
enum Theme {
    static let canvas = Color(nsColor: Daylight.canvas)
    static let grouped = Color(nsColor: Daylight.grouped)
    static let inset = Color(nsColor: Daylight.inset)
    static let pill = Color(nsColor: Daylight.pill)
    static let pillHover = Color(nsColor: Daylight.pillHover)
    static let segTrack = Color(nsColor: Daylight.segTrack)
    static let selection = Color(nsColor: Daylight.selection)
    static let line = Color(nsColor: Daylight.line)
    static let lineSoft = Color(nsColor: Daylight.lineSoft)
    static let ink = Color(nsColor: Daylight.ink)
    static let ink2 = Color(nsColor: Daylight.ink2)
    static let control = Color(nsColor: Daylight.control)
    static let muted = Color(nsColor: Daylight.muted)
    static let faint = Color(nsColor: Daylight.faint)
    static let graphite = Color(nsColor: Daylight.graphite)
    static let done = Color(nsColor: Daylight.done)
    static let waiting = Color(nsColor: Daylight.waiting)
    static let failed = Color(nsColor: Daylight.failed)
    static let destructive = Color(nsColor: Daylight.destructive)
    static let merged = Color(nsColor: Daylight.merged)
    static let switchOff = Color(nsColor: Daylight.switchOff)
    static let series = Daylight.series.map { Color(nsColor: $0) }
    static let heat = Daylight.heat.map { Color(nsColor: $0) }
    static let shade = Color.black.opacity(0)
    static let maxPageWidth: CGFloat = 1160
    static let headerHeight: CGFloat = 44
    static let sidebarWidth: CGFloat = 212
    static let inspectorWidth: CGFloat = 400
    static let cardRadius: CGFloat = 12
    static let popRadius: CGFloat = 11
    static let rowRadius: CGFloat = 7
    static let segRadius: CGFloat = 6
    static let barRadius: CGFloat = 3
    static let rowHeight: CGFloat = 30
    static let pixel: CGFloat = 0.5
}

struct Hairline: View {
    var axis: Axis = .horizontal
    var color = Theme.lineSoft
    var body: some View {
        color.frame(width: axis == .vertical ? Theme.pixel : nil, height: axis == .horizontal ? Theme.pixel : nil)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension Font {
    static func ui(_ size: CGFloat = 13, _ weight: Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

struct UITextStyle: ViewModifier {
    let size: CGFloat; let weight: Font.Weight; let color: Color
    func body(content: Content) -> some View { content.font(.ui(size, weight)).foregroundStyle(color) }
}

struct ChromeSurface: ViewModifier {
    enum Kind { case hairline, ruled, surface, well, panel }
    let kind: Kind; let radius: CGFloat; let fill: Color; let edge: Color

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch kind {
        case .hairline: content.overlay { border(shape) }
        case .ruled: content.overlay(alignment: .bottom) { Hairline() }
        case .surface: content.background(Theme.canvas).clipShape(shape).overlay { border(shape) }
        case .well: content.background(fill, in: shape)
        case .panel: content.background { shape.fill(fill) }.overlay { border(shape) }
        }
    }

    private func border(_ shape: RoundedRectangle) -> some View {
        shape.strokeBorder(edge, lineWidth: Theme.pixel).allowsHitTesting(false)
    }
}

extension View {
    func ui(_ size: CGFloat = 13, _ weight: Font.Weight = .regular, _ color: Color = Theme.ink) -> ModifiedContent<Self, UITextStyle> {
        modifier(UITextStyle(size: size, weight: weight, color: color))
    }
    func hairline(radius: CGFloat = Theme.rowRadius, color: Color = Theme.line) -> ModifiedContent<Self, ChromeSurface> {
        modifier(ChromeSurface(kind: .hairline, radius: radius, fill: .clear, edge: color))
    }
    func ruled() -> ModifiedContent<Self, ChromeSurface> {
        modifier(ChromeSurface(kind: .ruled, radius: 0, fill: .clear, edge: .clear))
    }
    func surfaceCard(radius: CGFloat = Theme.cardRadius, edge: Color = Theme.line) -> ModifiedContent<Self, ChromeSurface> {
        modifier(ChromeSurface(kind: .surface, radius: radius, fill: Theme.canvas, edge: edge))
    }
    func insetWell(radius: CGFloat = 10, color: Color = Theme.inset) -> ModifiedContent<Self, ChromeSurface> {
        modifier(ChromeSurface(kind: .well, radius: radius, fill: color, edge: .clear))
    }
    func floatingPanel(radius: CGFloat = Theme.popRadius, opacity: Double = 1) -> ModifiedContent<Self, ChromeSurface> {
        modifier(ChromeSurface(kind: .panel, radius: radius, fill: Theme.canvas.opacity(opacity), edge: Theme.line))
    }
}

struct TwoToneHeadline: View {
    let lead: String
    let rest: String
    var body: some View {
        let used = Text(lead).font(.ui(14, .semibold)).foregroundColor(Theme.ink)
        let breakdown = Text(rest).font(.ui(14)).foregroundColor(Theme.control)
        ViewThatFits(in: .horizontal) {
            (used + Text("  ") + breakdown).fixedSize()
            VStack(alignment: .leading, spacing: 5) {
                used
                breakdown
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Legend: View {
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 10, height: 3)
            Text(label).ui(11, .regular, Theme.control).fixedSize()
        }
    }
}

struct ModuleIcon: View {
    let name: String
    var size: CGFloat = 20
    var body: some View {
        Image(nsImage: BrandArt.image(name)).resizable().interpolation(.high)
            .scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct Notice: View {
    let title: String
    var detail = ""
    var body: some View {
        VStack(spacing: 8) {
            Text(title).ui(14, .medium)
            if !detail.isEmpty { Text(detail).ui(12, .regular, Theme.control).multilineTextAlignment(.center) }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
