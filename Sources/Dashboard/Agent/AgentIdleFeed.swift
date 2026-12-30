import Foundation
import Instrument
import WorkbenchCore

struct AgentIdleFeed: Sendable {
    struct Card: Sendable {
        let text: String
        let folder: String
        var target: RouterCandidate?
    }

    private let scope: RouterScope
    private let paths: [String]

    init(scope: RouterScope, workspaces: [WorkspaceEntry], profile: URL?) {
        let enabled = scope.folders.filter(\.enabled)
        self.scope = RouterScope(folders: enabled)
        let roots = enabled.isEmpty ? workspaces.filter(\.enabled).map(\.path) : enabled.map(\.path)
        var paths = [String]()
        for root in roots {
            let path = if let profile, root.hasPrefix("~/") { profile.path + root.dropFirst() } else { root }
            if !paths.contains(path) { paths.append(path) }
        }
        self.paths = paths
    }

    private static let prompts = [
        "从任务详情返回时，列表总是跳到顶部。帮我保留之前的筛选条件和滚动位置。",
        "帮我看看这次改动会影响哪些页面，列出需要回归的操作。",
        "查一下昨天的构建为什么失败，先找出最早报错的那一步。",
        "把登录超时的问题复现一遍，看看重新登录后草稿还在不在。",
        "整理一下今天合入的改动，写一份给测试同事的验收清单。"
    ]

    var fallback: [Card] {
        Self.prompts.enumerated().map { index, prompt in
            let path = paths.isEmpty ? "" : paths[index % paths.count]
            return Card(text: prompt, folder: Evidence.redact((path as NSString).lastPathComponent))
        }
    }

    func load(_ candidates: [RouterCandidate]) async -> [Card] {
        guard !paths.isEmpty else { return fallback.shuffled() }
        var cards = conversations(candidates)
        if cards.isEmpty, let path = paths.randomElement(), !Task.isCancelled {
            cards = documents(URL(fileURLWithPath: path, isDirectory: true))
        }
        if cards.count < 2 {
            let first = cards.first?.text
            cards += fallback.shuffled().filter { $0.text != first }
        }
        return cards
    }

    func conversations(_ candidates: [RouterCandidate]) -> [Card] {
        let groups = Dictionary(grouping: candidates.filter { !$0.isNew }, by: \.folderPath)
        var cards = [Card]()
        for path in paths.shuffled() {
            guard let rows = groups[path] else { continue }
            for row in rows.shuffled() where scope.folders.isEmpty || scope.allows(row.client, path) {
                let question = Self.clean(row.lastUserQuestion)
                let alternatives = [row.title, row.summaryText, row.topic]
                guard let text = question.count >= 6 ? question : alternatives.lazy.map(Self.clean).first(where: {
                    $0.count >= 4 && $0 != row.folderName
                }), !cards.contains(where: { $0.text == text }) else { continue }
                cards.append(Card(text: text, folder: Evidence.redact(row.folderName), target: row))
                if cards.count == 8 { return cards }
            }
        }
        return cards
    }

    private static func clean(_ raw: String) -> String {
        let text = Evidence.redact(raw).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text == "〔已隐藏〕" ? "" : String(text.prefix(96))
    }

    private func documents(_ root: URL) -> [Card] {
        guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileResourceTypeKey],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return [] }
        let folder = Evidence.redact(root.lastPathComponent)
        var cards = [Card]()
        for case let file as URL in entries.prefix(24) {
            let type = try? file.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType
            let text: String
            if type == .directory {
                text = "看看 \(Self.clean(file.lastPathComponent)) 里最近改了什么，哪些地方需要再测一遍？"
            } else if type == .regular && ["md", "txt"].contains(file.pathExtension.lowercased()) {
                let title = Self.heading(file) ?? Self.clean(file.deletingPathExtension().lastPathComponent)
                text = "帮我梳理《\(title)》里的需求，列出还需要确认的地方。"
            } else { continue }
            if !cards.contains(where: { $0.text == text }) { cards.append(Card(text: text, folder: folder)) }
            if cards.count == 8 { break }
        }
        return cards.shuffled()
    }

    private static func heading(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512),
              let line = String(decoding: data, as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).first,
              line.hasPrefix("#") else { return nil }
        let title = clean(String(line.drop(while: { $0 == "#" })))
        return title.isEmpty ? nil : title
    }
}
