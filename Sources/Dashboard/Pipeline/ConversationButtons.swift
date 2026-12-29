import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct ConversationButtons: View {
    enum Style { case standard, prominent, compact, inline }
    let state: DeliveryState
    let sources: [WorkSource]
    var style: Style = .standard
    var key = "open"

    var body: some View {
        let targets = sources.filter(\.canOpen)
        let minimal = style == .inline || style == .compact
        HStack(spacing: minimal ? 2 : 6) {
            ForEach(targets, id: \.client.rawValue) { source in
                let prefix = minimal || (style == .prominent && targets.count > 1) ? "" : "打开 "
                let title = style == .compact ? "↗" : prefix + source.client.name + " ↗"
                ActionButton(title, brand: source.client.brand, kind: minimal ? .ghost : .outline,
                             height: style == .prominent ? 33 : style == .inline ? 23 : 27) {
                    state.open(source)
                }
                .controlID(key + "-" + source.client.rawValue)
                .help(source.searchText)
                .accessibilityLabel("打开 \(source.client.name) · \(source.searchText)")
            }
        }.fixedSize()
    }
}

struct FinishButton: View {
    let state: DeliveryState
    let item: WorkItem
    var compact = false

    var body: some View {
        if state.canFinish(item) {
            ActionButton(compact ? "" : "标记收工", icon: compact ? "checkmark.square" : "checkmark",
                         tint: Theme.done, height: 25) { state.requestFinish(item) }
                .controlID("finish-" + item.id)
                .accessibilityLabel("标记收工 · " + item.title)
                .help("标记收工")
        }
    }
}

struct WorkActions: View {
    let state: DeliveryState
    let item: WorkItem

    var body: some View {
        let agent = terminalSource
        let event = item.latest
        SelectMenu(value: "", options: options, prompt: "更多操作", actions: true) { choice in
            switch choice {
            case "finish": state.requestFinish(item)
            case "terminal":
                if let agent { state.open(agent, terminal: true) }
            case "workspace": state.actions.revealRepository(URL(fileURLWithPath: event.workspace))
            case "branch": state.actions.copy(event.branch)
            case "mr": state.actions.copy(event.mr)
            case "id": state.actions.copy(item.id)
            default:
                if let source = item.sources.first(where: { $0.client.rawValue == choice }) {
                    state.actions.copy(source.conversation)
                }
            }
        }
    }

    private var terminalSource: WorkSource? {
        item.sources.first { $0.client == .antigravity && AntigravityLink($0.conversation) != nil }
    }

    private var options: [SelectOption<String>] {
        var list = [SelectOption("id", "复制任务 ID")]
        if state.canFinish(item) { list.insert(.init("finish", "标记收工"), at: 0) }
        if terminalSource != nil {
            list.append(.init("terminal", "在终端打开 agy", brand: .antigravity))
        }
        for source in item.sources where !source.conversation.isEmpty {
            list.append(.init(source.client.rawValue, "复制 \(source.client.name) 会话 ID", brand: source.client.brand))
        }
        if !item.latest.workspace.isEmpty { list.append(.init("workspace", "在访达中定位目录")) }
        if !item.latest.branch.isEmpty { list.append(.init("branch", "复制分支")) }
        if !item.latest.mr.isEmpty { list.append(.init("mr", "复制 MR")) }
        return list
    }
}

extension DeliveryState {
    func open(_ source: WorkSource, terminal: Bool = false, silent: Bool = false) {
        opening?.cancel()
        if launch != nil { launch = nil }
        opening = Task { await runOpen(source, terminal: terminal, silent: silent) }
    }

    func openEvent(_ eventID: Int64) {
        opening?.cancel()
        if launch != nil { launch = nil }
        opening = Task {
            var entry = data.feed.first { $0.id == eventID }
            if entry == nil {
                await reload().value
                guard !Task.isCancelled else { return }
                entry = data.feed.first { $0.id == eventID }
            }
            guard let entry else { return }
            await runOpen(entry.source, terminal: false, silent: true)
        }
    }

    private func runOpen(_ source: WorkSource, terminal: Bool, silent: Bool) async {
        do {
            let result: ConversationResult
            if terminal {
                try await actions.openTerminal(source)
                result = .terminal
            } else { result = try await actions.open(source) }
            guard !Task.isCancelled else { return }
            launch = LaunchFeedback(source, result: result)
            if silent && result != .opened { revealForFeedback?() }
        } catch {
            guard !Task.isCancelled else { return }
            launch = LaunchFeedback(source, failure: error.localizedDescription)
            if silent { revealForFeedback?() }
        }
    }
}
