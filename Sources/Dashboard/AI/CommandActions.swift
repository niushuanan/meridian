import Foundation
import Instrument
import WorkbenchCore
import MenuPanel

struct Command: Identifiable {
    enum Action: Equatable {
        case page(Page), account(String), task(String), today, efficiency, digest, ask
    }
    let action: Action
    let title: String
    var shortcut = ""
    var detail = ""
    var id: String { String(describing: action) }
}

extension Workspace {
    private func switchCommand(_ card: LoginCard) -> Command {
        let detail = card.quota?.windows.map { $0.label + " " + Display.percent($0.remaining) }.joined(separator: " · ")
        let label = accounts.aliases[card.id].map { $0 + " · " } ?? ""
        return Command(action: .account(card.id), title: "切换至 " + label + card.email + " (" + card.plan + ")",
                       detail: detail ?? "额度未知")
    }

    var choices: [Command] {
        if commands.hasFollowUp { return [Command(action: .ask, title: "在当前会话中追问")] }
        let pages = sidebarPages
        let hasDelivery = visiblePrimaryPages.contains(.pipeline) || pages.contains(.agent)
        let standby = pages.contains(.accounts) ? accounts.list.saved.filter { !$0.current && accounts.pending.isEmpty } : []
        let today = Command(action: .today, title: "打开今日 Token 预测明细")
        let digest = Command(action: .digest, title: "查看工作总结")
        if commands.answer != nil {
            var list = [Command]()
            let action = commands.recommendation
            if let card = standby.first(where: { "account:" + $0.id == action }) { list.append(switchCommand(card)) }
            if hasDelivery, action.hasPrefix("work:") {
                let id = action.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                if !id.isEmpty {
                    let title = delivery.activeEntries.first { $0.taskID == id }?.title ??
                        delivery.data.tasks.first { $0.id == id }?.title
                    list.append(.init(action: .task(id), title: title.map { "查看任务 · " + $0 } ?? "查看任务详情"))
                }
            }
            for step in commands.steps where step.status == "completed" {
                let next: Command
                switch step.name {
                case "meridian_token_stats": next = today
                case "meridian_accounts_status": next = .init(action: .page(.accounts), title: "查看账号额度")
                case "meridian_memory_snapshot": next = .init(action: .page(.memory), title: "查看内存占用明细")
                case "meridian_digest": next = digest
                case "meridian_work_inspect", "meridian_work_list":
                    next = .init(action: .page(.pipeline), title: "查看交付流水线")
                default: continue
                }
                if case .page(let page) = next.action {
                    if page == .pipeline ? !hasDelivery : !pages.contains(page) { continue }
                }
                if next.action == .today && !pages.contains(.token) { continue }
                if next.action == .digest && !hasDelivery { continue }
                if !list.contains(where: { $0.action == next.action }) { list.append(next) }
            }
            return list
        }
        var items = pages.enumerated().map { index, page in
            Command(action: .page(page), title: "打开" + title(for: page), shortcut: "⌘\(index + 1)")
        }
        if hasDelivery {
            items.append(Command(action: .page(.pipeline), title: "打开" + title(for: .pipeline)))
        }
        let settings = Command(action: .page(.settings), title: "打开系统设置", shortcut: "⌘,")
        items.append(settings)
        items += standby.map(switchCommand)
        if hasDelivery {
            items += delivery.activeEntries.map { lane in
                Command(action: .task(lane.taskID), title: "查看\(lane.state.label) · \(lane.title)")
            }
        }
        if pages.contains(.token) {
            items.append(Command(action: .efficiency, title: "打开开发效能", detail: Page.token.title))
            items.append(today)
        }
        if hasDelivery { items.append(digest) }
        let term = commands.trimmedQuery
        guard !term.isEmpty else { return items }
        let words = term.split(whereSeparator: \.isWhitespace)
        var matches = items.filter { item in
            let text: String
            if case .account = item.action { text = "切号 切换账号 " + title(for: .accounts) + " " + item.title }
            else if item.action == .page(.token) { text = item.title + " Token 统计" }
            else if item.action == .efficiency { text = item.title + " CI 提交" }
            else { text = item.title }
            return words.allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
        }
        if let provider = config.value.runtime.provider(for: .interactive) {
            let label = commands.issue.isEmpty ? "由 \(provider.name) 查证" : "重新提问"
            matches.append(.init(action: .ask, title: label))
        } else if !matches.contains(where: { $0.action == settings.action }) {
            matches.append(.init(action: settings.action, title: "在系统设置中选择 AI 引擎"))
        }
        return matches
    }

    func submit() {
        if commands.busy { commands.steer(); return }
        let options = choices
        if options.indices.contains(commands.index) { execute(options[commands.index]) }
    }
    func execute(_ command: Command) {
        guard !commands.busy else { return }
        switch command.action {
        case .page(let page):
            if page == .token { overviewTab = 0 }
            navigate(page)
        case .efficiency: overviewTab = 1; navigate(.token)
        case .account(let id): navigate(.accounts, id: id)
        case .task(let id): navigate(.pipeline, id: "work:" + id)
        case .today: overviewTab = 0; token.reset(); navigate(.token)
        case .digest: navigate(.pipeline, id: "digest")
        case .ask: commands.ask(page: page, task: (page == .pipeline || page == .agent) ? (delivery.selected ?? "") : "")
        }
    }
}
