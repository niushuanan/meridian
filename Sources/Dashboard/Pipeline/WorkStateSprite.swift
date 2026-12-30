import SwiftUI
import Instrument
import WorkbenchCore

// A state change can move the card to another column. Keep the short handoff on the page.
@MainActor @Observable final class WorkSpriteClock {
    struct Change {
        let id: String
        let event: Int64
        let previous: WorkState
        let start: Double
    }
    static let duration = 0.38
    @ObservationIgnored private var changes = [Change]()
    @ObservationIgnored private var pulse: Task<Void, Never>?
    @ObservationIgnored private(set) var viewers = 0
    private(set) var time = CACurrentMediaTime()

    func record(_ before: [WorkItem], _ after: [WorkItem]) {
        let now = CACurrentMediaTime()
        changes.removeAll { now - $0.start >= Self.duration }
        guard !before.isEmpty else { return }
        func keep(_ old: WorkItem, _ new: WorkItem) {
            guard old.state != new.state else { return }
            changes.append(Change(id: new.id, event: new.latest.id, previous: old.state, start: now))
        }
        // Only compare active rows and their counterparts, never pairs of archived tasks.
        for old in before.prefix(while: { $0.state != .done }) {
            if let new = after.first(where: { $0.id == old.id }) { keep(old, new) }
        }
        for new in after.prefix(while: { $0.state != .done }) {
            if let old = before.first(where: { $0.id == new.id }), old.state == .done { keep(old, new) }
        }
    }

    func change(for item: WorkItem, at now: Double) -> Change? {
        changes.last { $0.event == item.latest.id && $0.id == item.id && now - $0.start < Self.duration }
    }

    func join() {
        viewers += 1
        guard viewers == 1 else { return }
        time = CACurrentMediaTime()
        pulse = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard let self else { return }
                self.time = CACurrentMediaTime()
            }
        }
    }

    func leave() {
        viewers -= 1
        if viewers == 0 { pulse?.cancel(); pulse = nil }
    }
}

struct WorkStateSprite: View {
    let state: DeliveryState
    let item: WorkItem
    var size: CGFloat = 24
    @Environment(\.factoryAnimating) private var animate
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var onScreen = true
    @State private var nodStart = -1.0

    private var destination: WorkSource? {
        guard item.state == .working else { return nil }
        return item.sources.first { $0.client == item.latest.client && $0.canOpen }
    }

    var body: some View {
        let active = animate && onScreen && !reduced
        let hint = destination.map { "打开 \($0.client.name) 对话" } ??
            (item.state == .needsYou ? "查看待确认事项" : item.state == .blocked ? "查看卡点" : "查看任务详情")
        Button {
            if let destination { state.open(destination) }
            else { state.selected = item.id }
        } label: {
            artwork(active).frame(width: size, height: size).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityLabel(item.state.label).accessibilityHint(hint)
        .help(item.state.label + " · " + hint).controlID("sprite-" + item.id)
        .onScrollVisibilityChange(threshold: 0.01) { onScreen = $0 }
        .onHover { inside in
            if inside && active && item.state == .done { nodStart = CACurrentMediaTime() }
        }
    }

    @ViewBuilder private func artwork(_ active: Bool) -> some View {
        let clock = state.spriteClock
        let now = CACurrentMediaTime()
        let change = active ? clock.change(for: item, at: now) : nil
        if active && (item.state != .done || change != nil || now - nodStart < 0.62) {
            let tick = clock.time
            let offset = Double(item.id.utf8.reduce(0) { $0 + Int($1) } % 97) * 0.37
            let mix = change.map { SpriteClips.ease(tick - $0.start, 0, WorkSpriteClock.duration) } ?? 1
            WorkSpriteArt(state: item.state, time: tick + offset, previous: change?.previous, mix: mix, nod: tick - nodStart)
                .onAppear { clock.join() }.onDisappear { clock.leave() }
        } else {
            WorkSpriteArt(state: item.state, time: 0.7)
        }
    }
}

struct WorkStamp: View {
    let state: DeliveryState
    let item: WorkItem

    var body: some View {
        HStack(spacing: 6) {
            WorkTime(state: state, item: item)
            WorkStateSprite(state: state, item: item)
        }
    }
}

struct WorkTime: View {
    let state: DeliveryState
    let item: WorkItem
    var body: some View {
        Text(item.stamp(at: state.elapsedThrough)).ui(11.5, .medium, Theme.control).fixedSize()
            .help(item.state == .done ? (item.elapsed >= 1 ? "任务总耗时" : "完成时间") : "本环节停留时间")
    }
}
