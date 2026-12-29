import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

private enum FactoryMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var factoryAnimating: Bool {
        get { self[FactoryMotionKey.self] }
        set { self[FactoryMotionKey.self] = newValue }
    }
}

extension WorkState {
    var ink: Color {
        switch self {
        case .needsYou: Color(nsColor: NSColor(rgb: 0x996010))
        case .working: Theme.graphite
        case .blocked: Theme.failed
        case .paused: Theme.control
        case .done: Color(nsColor: NSColor(rgb: 0x397955))
        }
    }
    var wash: Color {
        switch self {
        case .needsYou: Color(nsColor: NSColor(rgb: 0xFFF2DA))
        case .done: Color(nsColor: NSColor(rgb: 0xEAF6ED))
        default: Theme.pill
        }
    }
}

enum FactoryStyle {
    static let motion = Animation.spring(duration: 0.32, bounce: 0.08)
    static let amberEdge = Color(nsColor: NSColor(rgb: 0xE6CFAF))
    static let warmTop = Color(nsColor: NSColor(rgb: 0xFFFBF5))

    static func elapsed(_ seconds: TimeInterval) -> String {
        let n = max(0, Int(seconds))
        if n == 0 { return "不到 1s" }
        if n < 60 { return "\(n)s" }
        if n < 3600 { return "\(n / 60)m" }
        if n < 86400 { return "\(n / 3600)h \(n / 60 % 60)m" }
        return "\(n / 86400)天 \(n % 86400 / 3600)h"
    }

    static func ago(_ date: Date, now: Date) -> String {
        let elapsed = Int(now.timeIntervalSince(date))
        if elapsed < 60 { return "刚刚" }
        if elapsed < 3600 { return "\(elapsed / 60)m 前" }
        if elapsed < 86400 { return "\(elapsed / 3600)h 前" }
        return Display.date(date, "MM/dd HH:mm")
    }
}

struct StageCaption: View {
    let stage: WorkStage
    var body: some View {
        Text(stage == .other ? stage.label : stage.number + " " + stage.label)
            .ui(11.5, .medium, Theme.muted).fixedSize()
    }
}

struct WorkBadge: View {
    let state: WorkState
    var body: some View {
        Text(state.label).ui(11.5, .medium, state.ink).fixedSize()
            .padding(.horizontal, 7).frame(height: 21).insetWell(radius: 6, color: state.wash)
    }
}

struct ClientEmblem: View {
    let client: WorkClient
    var size: CGFloat = 17
    var live = false
    @Environment(\.factoryAnimating) private var animate
    var body: some View {
        BrandSymbol(brand: client.brand).frame(width: size, height: size)
            .background {
                if live && animate {
                    Capsule().fill(Theme.series[1].opacity(0.14))
                        .phaseAnimator([false, true]) { halo, pulse in
                            halo.scaleEffect(pulse ? 1.56 : 1.05).opacity(pulse ? 0.25 : 0.88)
                        } animation: { _ in .easeInOut(duration: 1.55) }
                }
            }
            .geometryGroup()
    }
}

struct ClientLine: View {
    let sources: [WorkSource]
    var size: CGFloat = 17
    var live = false
    var aligned = false

    var body: some View {
        Group {
            switch aligned ? sources.count : 0 {
            case 0: row(sources.prefix(4), size: size, gap: 5)
            case 1: row(sources[...], size: 20, gap: 0)
            case 2: row(sources[...], size: 15, gap: 4)
            case 3: row(sources[...], size: 11, gap: 1.5)
            default:
                VStack(spacing: 2) {
                    row(sources.prefix(2), size: 9, gap: 2)
                    row(sources[2..<4], size: 9, gap: 2)
                }
            }
        }
        .fixedSize()
        .frame(width: aligned ? 36 : nil, height: aligned ? 20 : nil)
        .help(sources.map(\.client.name).joined(separator: "、"))
    }

    private func row(_ clients: ArraySlice<WorkSource>, size: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(clients, id: \.client.rawValue) { source in
                ClientEmblem(client: source.client, size: size, live: live)
            }
        }
    }
}

struct WorkListTitle: View {
    let item: WorkItem
    var body: some View {
        Text(item.title).ui(13.5, .semibold)
            .lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
            .help(item.title).scrollTargetFrame("work-title-" + item.id)
    }
}

struct WorkMeter: View {
    let event: WorkEvent
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing: 9) {
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { segment in
                    GeometryReader { bounds in
                        let fraction = min(1, max(0, Double(event.progress - segment * 20) / 20))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.segTrack)
                            Capsule().fill(event.state.ink).frame(width: bounds.size.width * fraction)
                        }
                    }
                }
            }.frame(height: 4.5)
            Text("\(event.progress)%").ui(11.5, .medium, Theme.control)
                .contentTransition(reduced ? .identity : .numericText()).fixedSize()
        }.animation(reduced ? nil : .easeInOut(duration: 0.36), value: event.progress)
    }
}

struct FactoryHeading: View {
    let title: String
    var count: Int?
    var color = Theme.ink
    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if let count { Text("·  \(count)") }
        }.ui(count == nil ? 15 : 12.5, .semibold, color)
    }
}
