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

extension WorkItem {
    func stamp(at now: Date) -> String {
        if state == .done { return elapsed >= 1 ? FactoryStyle.elapsed(elapsed) : Display.date(latest.date, "HH:mm") }
        return FactoryStyle.elapsed(visits.last?.seconds(at: now) ?? 0)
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
    let workflow: WorkflowConfig
    var body: some View {
        Text(workflow.caption(stage)).ui(11.5, .medium, Theme.control).lineLimit(1).help(workflow.caption(stage))
    }
}

// The same 1.55 s halo can run in the compositor without invalidating the timeline at display rate.
private struct LiveHalo: NSViewRepresentable {
    let diameter: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let halo = CALayer()
        halo.backgroundColor = Daylight.series[1].withAlphaComponent(0.14).cgColor
        view.layer = halo
        view.wantsLayer = true
        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = 1.05 / 1.56
        zoom.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.88
        fade.toValue = 0.25
        for effect in [zoom, fade] {
            effect.duration = 1.55
            effect.autoreverses = true
            effect.repeatCount = .infinity
            effect.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            halo.add(effect, forKey: effect.keyPath)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.layer?.cornerRadius = diameter / 2
    }
}

struct ClientEmblem: View {
    let agent: AgentProfile
    var size: CGFloat = 17
    var live = false
    @Environment(\.factoryAnimating) private var animate
    var body: some View {
        AgentLogo(agent: agent, size: size)
            .background {
                if live && animate {
                    let diameter = size * 1.56
                    LiveHalo(diameter: diameter).frame(width: diameter, height: diameter)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .geometryGroup()
    }
}

struct LaunchEmblem: View {
    let agent: AgentProfile
    let rotating: Bool

    var body: some View {
        let emblem = ClientEmblem(agent: agent, size: 25, live: true).frame(width: 38, height: 38)
        if rotating {
            emblem.phaseAnimator([false, true]) { logo, phase in
                logo.scaleEffect(phase ? 1.08 : 1)
            } animation: { _ in .easeInOut(duration: 1.5) }
        } else { emblem }
    }
}

struct ClientLine: View {
    let sources: [WorkSource]
    let agents: [AgentProfile]
    var size: CGFloat = 17
    var live = false
    var aligned = false

    var body: some View {
        Group {
            switch aligned ? sources.count : 0 {
            case 0:
                HStack(spacing: 4) {
                    row(sources.prefix(4), size: size, gap: 5)
                    if sources.count > 4 { overflow }
                }
            case 1: row(sources[...], size: 20, gap: 0)
            case 2: row(sources[...], size: 15, gap: 4)
            case 3: row(sources[...], size: 11, gap: 1.5)
            default:
                HStack(spacing: 2) {
                    VStack(spacing: 2) {
                        row(sources.prefix(2), size: 9, gap: 2)
                        row(sources[2..<4], size: 9, gap: 2)
                    }
                    if sources.count > 4 { overflow }
                }
            }
        }
        .fixedSize()
        .frame(width: aligned ? 36 : nil, height: aligned ? 20 : nil)
        .help(sources.map { agents.identity($0.client).name + " " + $0.searchText }.joined(separator: "\n"))
    }

    private var overflow: some View {
        Text("+\(sources.count - 4)").ui(aligned ? 9 : 11, .medium, Theme.control)
    }

    private func row(_ clients: ArraySlice<WorkSource>, size: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(clients, id: \.windowID) { source in
                ClientEmblem(agent: agents.identity(source.client), size: size, live: live)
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
            if event.state == .done {
                Capsule().fill(Theme.done).frame(height: 4.5)
            } else {
                segments
            }
            Text("\(event.progress)%").ui(11.5, .medium, event.state == .done ? event.state.ink : Theme.control)
                .contentTransition(reduced ? .identity : .numericText()).fixedSize()
        }.animation(reduced ? nil : .easeInOut(duration: 0.36), value: event.progress)
    }

    private var segments: some View {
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
