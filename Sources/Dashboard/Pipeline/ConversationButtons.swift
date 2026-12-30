import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

extension WorkSource {
    var windowID: String { "\(client.rawValue.utf8.count):" + client.rawValue + conversation }
}

private struct ConversationTarget: Identifiable {
    let origin: WorkSource
    let client: AgentProfile
    let repeated: Bool
    var id: String { origin.windowID }
    var label: String {
        repeated ? client.name + " · " + String(origin.conversation.suffix(6)) : client.name
    }
    var opens: Bool { client.opens(origin) }
    var detail: String {
        let action = opens ? "打开 " : "复制会话 ID · "
        return action + label + " · " + origin.searchText
    }
}

struct ConversationButtons: View {
    enum Style { case standard, prominent, compact, inline }
    let state: DeliveryState
    let sources: [WorkSource]
    var style: Style = .standard
    var key = "open"

    private var targets: [ConversationTarget] {
        let counts = Dictionary(grouping: sources, by: \.client.rawValue)
        return sources.compactMap { origin in
            let client = state.agents.identity(origin.client)
            guard !origin.conversation.isEmpty || client.opens(origin) else { return nil }
            return ConversationTarget(origin: origin, client: client, repeated: counts[client.id]?.count != 1)
        }
    }

    var body: some View {
        let targets = targets
        let compact = style == .compact || targets.count > 2 || targets.contains { $0.repeated || $0.client.name.count > 14 }
        HStack(spacing: compact || style == .inline ? 2 : 6) {
            ForEach(targets.prefix(4)) { source in
                let prefix = style == .inline || targets.count > 1 ? "" : "打开 "
                let action = source.opens ? prefix + source.client.name + " ↗" : "复制 " + source.client.name + " 会话 ID"
                let title = compact ? (source.client.brand == nil ? String(source.client.name.prefix(1)) : "") : action
                ActionButton(title, brand: source.client.brand, kind: .ghost,
                             height: style == .prominent ? 33 : style == .inline ? 23 : 27) {
                    activate(source)
                }
                .controlID(key + "-" + (source.repeated ? source.id : source.client.id))
                .help(source.detail)
                .accessibilityLabel(source.detail)
            }
            if targets.count > 4 {
                let options = targets.dropFirst(4).map {
                    SelectOption($0.id, $0.detail, brand: $0.client.brand)
                }
                SelectMenu(value: "", options: options, maxWidth: 64, prompt: "+\(options.count)") { id in
                    if let target = targets.first(where: { $0.id == id }) { activate(target) }
                }.controlID(key + "-more").accessibilityLabel("还有 \(options.count) 个对话")
            }
        }.fixedSize()
    }

    private func activate(_ target: ConversationTarget) {
        if target.opens { state.open(target.origin) }
        else {
            state.actions.copy(target.origin.conversation)
            state.launch = LaunchFeedback(target.origin, agent: target.client, result: .copied)
        }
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

    private enum Choice: Equatable {
        case more, finish, workspace, branch, mr, id, terminal(WorkSource), copy(WorkSource)
    }

    var body: some View {
        let event = item.latest
        SelectMenu(value: Choice.more, options: options, prompt: "更多操作", actions: true) { choice in
            switch choice {
            case .more: break
            case .finish: state.requestFinish(item)
            case .terminal(let source): state.open(source, terminal: true)
            case .workspace: state.actions.revealRepository(URL(fileURLWithPath: event.workspace))
            case .branch: state.actions.copy(event.branch)
            case .mr: state.actions.copy(event.mr)
            case .id: state.actions.copy(item.id)
            case .copy(let source): state.actions.copy(source.conversation)
            }
        }
    }

    private var options: [SelectOption<Choice>] {
        var list = [SelectOption(Choice.id, "复制任务 ID")]
        if state.canFinish(item) { list.insert(.init(.finish, "标记收工"), at: 0) }
        let counts = Dictionary(grouping: item.sources, by: \.client.rawValue)
        for source in item.sources where !source.conversation.isEmpty {
            let agent = state.agents.identity(source.client)
            let label = ConversationTarget(origin: source, client: agent, repeated: counts[agent.id]?.count != 1).label
            if agent.enabled, agent.adapter == .antigravity, agent.launchCommand.isEmpty,
               AntigravityLink(source.conversation) != nil {
                list.append(.init(.terminal(source), "在终端打开 " + label, brand: agent.brand))
            }
            list.append(.init(.copy(source), "复制 \(label) 会话 ID", brand: agent.brand))
        }
        if !item.latest.workspace.isEmpty { list.append(.init(.workspace, "在访达中定位目录")) }
        if !item.latest.branch.isEmpty { list.append(.init(.branch, "复制分支")) }
        if !item.latest.mr.isEmpty { list.append(.init(.mr, "复制 MR")) }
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
            launch = LaunchFeedback(source, agent: agents.identity(source.client), result: result)
            if silent && result != .opened { revealForFeedback?() }
        } catch {
            guard !Task.isCancelled else { return }
            launch = LaunchFeedback(source, agent: agents.identity(source.client), failure: error.localizedDescription)
            if silent { revealForFeedback?() }
        }
    }
}
