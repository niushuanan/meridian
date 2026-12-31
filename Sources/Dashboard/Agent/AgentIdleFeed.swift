import Foundation
import Instrument
import WorkbenchCore

struct AgentIdleFeed: Sendable {
    struct Card: Sendable {
        let client: WorkClient
        let folderPath: String
        var folder: String { Evidence.redact((folderPath as NSString).lastPathComponent) }
        let destination: String
        let prompt: String
        var target: RouterCandidate?
    }

    private let scope: RouterScope
    private let clients: [WorkClient]
    private let roots: [(path: String, clients: [WorkClient])]
    private let workspaces: [WorkspaceEntry]
    private let profile: URL?

    init(scope: RouterScope, config: WorkbenchConfig, profile: URL?) {
        self.scope = scope
        workspaces = config.workspaces
        self.profile = profile
        var clients = config.routeAgents.map(\.client)
        if let index = clients.firstIndex(where: { $0.rawValue == config.routing.defaultAgentID }) {
            clients.insert(clients.remove(at: index), at: 0)
        }
        if clients.isEmpty { clients = [.antigravity] }
        self.clients = clients

        let enabled = scope.folders.filter(\.enabled)
        var roots = [(path: String, clients: [WorkClient])]()
        let entries = config.workspaces.filter(\.enabled)
        for raw in scope.folders.isEmpty ? entries.map(\.path) : enabled.map(\.path) {
            let path = if let profile, raw.hasPrefix("~/") { profile.path + raw.dropFirst() } else { raw }
            guard !roots.contains(where: { $0.path == path }) else { continue }
            let allowed = clients.filter { client in
                if !enabled.isEmpty { return scope.allows(client, raw) }
                return entries.contains { $0.path == raw && $0.applies(to: client.rawValue) }
            }
            if !allowed.isEmpty { roots.append((path, allowed)) }
        }
        self.roots = roots
    }

    private static let prompts = [
        ("列表位置恢复", "从任务详情返回时，列表总是跳到顶部。帮我保留之前的筛选条件和滚动位置。"),
        ("回归范围", "帮我看看这次改动会影响哪些页面，列出需要回归的操作。"),
        ("构建失败排查", "查一下昨天的构建为什么失败，先找出最早报错的那一步。"),
        ("登录超时", "把登录超时的问题复现一遍，看看重新登录后草稿还在不在。"),
        ("验收清单", "整理一下今天合入的改动，写一份给测试同事的验收清单。")
    ]
    private static let followUps = [
        "接着上次的讨论，帮我看看还有哪些问题没解决。",
        "把目前的进度整理一下，告诉我下一步先做什么。",
        "按刚才的方案走一遍，看看还有哪里需要调整。"
    ]

    var fallback: [Card] {
        Self.prompts.enumerated().map { index, pair in
            let root = roots.isEmpty ? (path: "Meridian", clients: clients) : roots[index % roots.count]
            let client = root.clients[index % root.clients.count]
            return Card(client: client, folderPath: root.path,
                        destination: "新对话 · " + pair.0, prompt: pair.1)
        }
    }

    func load(_ candidates: [RouterCandidate]) async -> [Card] {
        var cards = conversations(candidates)
        if cards.count >= 2 { return cards }
        if cards.isEmpty, let profile, let root = roots.randomElement(), !Task.isCancelled {
            cards = documents(root.path, client: root.clients[0], profile: profile)
        }
        if cards.count < 2 {
            let first = cards.first?.prompt
            cards += fallback.filter { $0.prompt != first }
        }
        let newTargets = candidates.filter(\.isNew)
        for index in cards.indices where cards[index].target == nil {
            let card = cards[index]
            cards[index].target = newTargets.first { $0.client == card.client && $0.folderPath == card.folderPath }
        }
        return cards
    }

    func conversations(_ candidates: [RouterCandidate]) -> [Card] {
        let groups = Dictionary(grouping: candidates.filter { !$0.isNew }, by: \.folderPath)
        var cards = [Card]()
        for root in roots.shuffled() {
            guard let rows = groups[root.path] else { continue }
            for row in rows.shuffled() where root.clients.contains(row.client) {
                guard !cards.contains(where: { $0.target == row }) else { continue }
                let topic = Self.clean(row.destination)
                let destination = topic.isEmpty ? "继续当前对话" : topic
                let title = Self.clean(row.title)
                let summary = Self.clean(row.summaryText)
                let shortened = row.topic.isEmpty && summary != destination && summary.hasPrefix(destination)
                let prompt = [Self.clean(row.lastUserQuestion), summary].first {
                    $0.count >= 6 && $0 != title && $0 != destination && !(shortened && $0.hasPrefix(destination))
                } ?? Self.followUps.first { line in
                    line != destination && !cards.contains { $0.prompt == line }
                }
                guard let prompt, !cards.contains(where: { $0.prompt == prompt }) else { continue }
                cards.append(Card(client: row.client, folderPath: row.folderPath,
                                  destination: destination, prompt: prompt, target: row))
                if cards.count == 8 { return cards }
            }
        }
        return cards
    }

    private static func clean(_ raw: String) -> String {
        let paths = #"(?i)(?:~|/Volumes)/(?:[^/\r\n，。；、：！？“”‘’"',;\x60)\]}>]*/)*[^\s，。；、：！？“”‘’"',;\x60)\]}>]*"#
        let text = Evidence.redact(raw).replacingOccurrences(of: paths, with: "〔已隐藏〕", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text == "〔已隐藏〕" ? "" : String(text.prefix(96))
    }

    private func documents(_ path: String, client: WorkClient, profile: URL) -> [Card] {
        let entries = WorkspaceProbe.topLevel(path, in: scope, workspaces: workspaces, profile: profile)
        var cards = [Card]()
        for entry in entries {
            let title = Self.clean(entry.title)
            guard !title.isEmpty else { continue }
            let text = entry.directory ? "看看 \(title) 里最近改了什么，哪些地方需要再测一遍？"
                                       : "帮我梳理《\(title)》里的需求，列出还需要确认的地方。"
            if !cards.contains(where: { $0.prompt == text }) {
                cards.append(Card(client: client, folderPath: path, destination: "新对话", prompt: text))
            }
            if cards.count == 8 { break }
        }
        return cards.shuffled()
    }
}
