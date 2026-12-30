import SwiftUI
import Instrument
import WorkbenchCore

@MainActor @Observable final class AgentFlight {
    var start: Date?
    var receipt: DispatchReceipt?
    var origin = CGPoint.zero
    var pipeline = CGPoint.zero
    var compact = CGPoint.zero
    var landing = false
    var arrived: Date?
    var poster: Double?
    var previousCount: Int?
    @ObservationIgnored var activeCount: () -> Int? = { nil }
    @ObservationIgnored var refresh: () -> Void = {}
    @ObservationIgnored private var sequence: Task<Void, Never>?

    func clear() {
        sequence?.cancel()
        start = nil
        receipt = nil
        landing = false
        arrived = nil
        previousCount = nil
        poster = nil
    }

    func launch(_ result: DispatchReceipt, floating: Bool) -> Duration {
        receipt = result
        if floating {
            refresh()
            return .milliseconds(100)
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let launchTime = Date()
        sequence = Task {
            do {
                if !reduced {
                    try await Task.sleep(for: .milliseconds(200))
                    start = launchTime
                    try await Task.sleep(for: .milliseconds(460))
                }
                landing = true
                previousCount = nil
                refresh()
                try await Task.sleep(for: .milliseconds(40))
                start = nil
                arrived = Date()
                try await Task.sleep(for: .milliseconds(350))
                landing = false
                try await Task.sleep(for: .milliseconds(3250))
                clear()
            } catch { return }
        }
        return reduced ? .milliseconds(60) : .milliseconds(700)
    }
}

struct FlightTrail: View {
    let flight: AgentFlight
    let collapsed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        if let start = flight.start, !reduced {
            let from = flight.origin
            let to = collapsed ? flight.compact : flight.pipeline
            TimelineView(.animation(paused: flight.poster != nil)) { tick in
                let elapsed = flight.poster ?? tick.date.timeIntervalSince(start)
                let progress = min(1, max(0, (elapsed - 0.20) / 0.5))
                Canvas { ctx, _ in
                    let first = CGPoint(x: from.x - 56, y: from.y - 135)
                    let last = CGPoint(x: to.x + (from.x - to.x) * 0.34, y: to.y - 70)
                    for i in (0...5).reversed() {
                        let t = max(0, progress - Double(i) * 0.037)
                        let p = Self.curve(from, first, last, to, t)
                        let r = 4 - Double(i) * 0.55
                        let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
                        if i == 0 {
                            let glow = Gradient(colors: [HudPalette.accent.opacity(0.36), HudPalette.accent.opacity(0)])
                            ctx.fill(Path(ellipseIn: rect.insetBy(dx: -14, dy: -14)),
                                     with: .radialGradient(glow, center: p, startRadius: 3, endRadius: 18))
                        }
                        ctx.fill(Path(ellipseIn: rect), with: .color(HudPalette.accent.opacity(1 - Double(i) * 0.16)))
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private static func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        func value(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
            a * u * u * u + 3 * b * t * u * u + 3 * c * t * t * u + d * t * t * t
        }
        return CGPoint(x: value(a.x, b.x, c.x, d.x), y: value(a.y, b.y, c.y, d.y))
    }
}

// The page enters dispatched 200 ms before takeoff. HUD receipts have no flight.
struct FlightDestination: View {
    let agent: AgentState
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let flight = agent.flight
        if agent.stage == .dispatched && !agent.floating {
            Color.clear
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let bounds = proxy.frame(in: .global)
                    return CGPoint(x: bounds.midX, y: bounds.midY)
                } action: { center in
                    if compact { flight.compact = center }
                    else { flight.pipeline = center }
                }
                .allowsHitTesting(false)
        }
        if flight.landing {
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(HudPalette.accent.opacity(0.1))
                .hairline(color: HudPalette.accent.opacity(0.4))
                .transition(reduced ? .identity : .asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.10)),
                    removal: .opacity.animation(.easeOut(duration: 0.6))))
                .allowsHitTesting(false)
        }
    }
}

struct DispatchToast: View {
    let receipt: DispatchReceipt
    let date: Date
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 18, style: .circular)
        HStack(spacing: 9) {
            ClientMark(client: receipt.client)
            Image(systemName: "checkmark").ui(11, .bold, Theme.done)
            Text(receipt.taskID.isEmpty ? (receipt.queued ? "已排队，任务卡未保存" : "已发送，任务卡未保存") :
                 (receipt.queued ? "已排队 · " : "已派发至 ") + receipt.destination)
                .ui(12.5, .medium, Theme.ink2).lineLimit(1)
            Hairline(axis: .vertical, color: Theme.line).frame(height: 12)
            Button("前往交付流水线 →", action: open)
                .ui(12.5, .semibold, HudPalette.deep).fixedSize()
                .buttonStyle(.plain).focusEffectDisabled().controlID("agent-pipeline")
        }
        .padding(.horizontal, 16).frame(height: 36)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) {
            if !reduced {
                TimelineView(.animation(minimumInterval: 1 / 30)) { tick in
                    let part = min(1, max(0, 1 - tick.date.timeIntervalSince(date) / 3.6))
                    GeometryReader { bounds in
                        Capsule().fill(HudPalette.accent).frame(width: bounds.size.width * part)
                    }
                }.frame(height: 1.5).padding(.horizontal, 16)
            }
        }
        .clipShape(outline)
        .overlay { outline.strokeBorder(Theme.line, lineWidth: Theme.pixel).allowsHitTesting(false) }
        .transition(.opacity)
    }
}
