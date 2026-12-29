import Foundation
@testable import Instrument
@testable import WorkbenchCore

@MainActor private final class ConversationSpy: ConversationExecutor {
    var opened: URL?, command: URL?, folder: URL?
    var bundle = "", clipboard = ""
    var accessibilityTrusted = false
    var chosen: WorkSource?
    var match = true
    func open(_ url: URL) -> Bool { opened = url; return true }
    func openApplicationURL(_ url: URL, bundleID: String) async throws { opened = url; bundle = bundleID }
    func openTerminal(_ url: URL) async throws { command = url }
    func activate(bundleID: String) async throws -> pid_t { bundle = bundleID; return 77 }
    func select(_ source: WorkSource, pid: pid_t) async throws {
        precondition(bundle == "com.google.antigravity" && pid == 77)
        guard match else { throw Problem("没有匹配的对话") }
        chosen = source
    }
    func copy(_ text: String) { clipboard = text }
    func reveal(_ folder: URL) { self.folder = folder }
}

extension Core {
    @MainActor func testConversations() async throws {
        let fm = FileManager.default
        let profile = Self.scratch.appending(path: "conversations \(UUID().uuidString)")
        let binary = profile.appending(path: ".local/bin/agy")
        let thread = UUID().uuidString.lowercased()
        let agent = UUID().uuidString.lowercased()
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: profile) }
        // Presence of the CLI must never change the default application.
        try Data().write(to: binary)
        equal(chmod(binary.path, 0o700), 0)
        let spy = ConversationSpy()
        let actions = ConversationActions(profile: profile, temporary: profile, executor: spy)
        try await actions.open(WorkSource(.codex, thread))
        equal(spy.opened?.absoluteString, "codex://threads/" + thread)
        let source = WorkSource(.antigravity, agent, title: "复测「归属」 · 方案 B")
        let permission = try await actions.open(source)
        equal(permission, .needsAccessibility)
        equal(spy.bundle, "com.google.antigravity")
        equal(spy.clipboard, agent)
        equal(spy.chosen, nil)
        precondition(actions.openAccessibilitySettings())
        equal(spy.opened?.absoluteString, "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        equal(spy.command, nil)
        try await actions.open(WorkSource(.antigravity, "", title: source.title))
        equal(spy.clipboard, source.title)
        try await actions.open(WorkSource(.antigravity, agent))
        equal(spy.clipboard, agent)
        equal(spy.command, nil)
        spy.accessibilityTrusted = true
        spy.clipboard = "用户原有的内容"
        let opened = try await actions.open(source)
        equal(opened, .opened)
        equal(spy.chosen, source)
        equal(spy.clipboard, "用户原有的内容")
        spy.match = false
        do {
            try await actions.open(source)
            throw Problem("未匹配时不能报直达成功")
        } catch { equal(error.localizedDescription, "没有匹配的对话") }
        equal(spy.clipboard, "用户原有的内容")
        checkAntigravity(source)
        actions.revealRepository(profile)
        equal(spy.folder, profile)
        try await actions.openTerminal(source)
        guard let script = spy.command else { throw Problem("No terminal command") }
        equal(script.pathExtension, "command")
        for path in [script, script.deletingLastPathComponent()] {
            let attrs = try fm.attributesOfItem(atPath: path.path)
            equal((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        }
        let text = try String(contentsOf: script, encoding: .utf8)
        precondition(text.contains("exec '\(binary.path)' --conversation '\(agent)'") && !text.contains(source.title))
        equal(AntigravityLink(agent + "'; echo unsafe"), nil)
        equal(CodexLink("../" + thread), nil)
        print("PASS Conversations · sidebar URL/ID, direct ID picker, permission, clipboard, Codex thread and terminal")
    }

    private func checkAntigravity(_ source: WorkSource) {
        let target = AntigravityTarget(source)
        let title = source.title, id = source.conversation
        let other = UUID().uuidString.lowercased()
        let url = URL(string: "http://127.0.0.1:59682/c/" + id)!
        let otherURL = URL(string: "http://127.0.0.1:59682/c/" + other)!
        equal(AntigravityTarget.conversationID(from: url), id)
        equal(AntigravityTarget.conversationID(from: URL(string: "http://127.0.0.1:59682/?project=" + id)), nil)
        equal(target.sidebarIndex(urls: [otherURL, url], titles: [title, "Totally Different Title"]), 1)
        equal(target.sidebarIndex(urls: [otherURL], titles: [title]), nil)
        equal(target.sidebarIndex(["复测「归属」…", title]), 1)
        equal(target.sidebarIndex(["复测「归属」..."]), 0)
        equal(target.sidebarIndex([title + " 一", title + " 二"]), nil)
        equal(target.sidebarIndex([title, title]), nil)
        let short = AntigravityTarget(.init(.antigravity, "", title: "交班清单"))
        equal(short.sidebarIndex(["交班清单导出"]), nil)
        equal(short.sidebarIndex(["交班"]), nil)
        equal(short.sidebarIndex(["交班…"]), 0)
        equal(AntigravityTarget(.init(.antigravity, "", title: "交班清单...")).sidebarIndex(["交班清单导出"]), 0)
        equal(target.sidebarIndex(["不相干的标题"]), nil)
        equal(target.queries, [id])
        equal(AntigravityTarget(.init(.antigravity, "", title: title)).queries, [title])
        equal(AntigravityTarget(.init(.antigravity, id)).queries, [id])
        precondition(target.matchesFirst([title, "项目"], query: title, selected: true, focused: true))
        precondition(!target.matchesFirst(["代码", title], query: title, selected: true, focused: true))
        precondition(!target.matchesFirst([title], query: title, selected: false, focused: true))
        precondition(!target.matchesFirst([title], query: title, selected: true, focused: false))
        precondition(target.matchesFirst(["新标题", "项目", id], query: id, selected: true, focused: true))
        precondition(target.matchesFirst(["新标题", "项目", id.uppercased()], query: id, selected: true, focused: true))
        precondition(AntigravityTarget(.init(.antigravity, id, title: id)).matchesFirst(["新标题", "项目", id], query: id, selected: true, focused: true))
        precondition(!target.matchesFirst(["新标题", "项目", other], query: id, selected: true, focused: true))
        let page = title + " - 项目 - Antigravity"
        precondition(target.isOpen("Antigravity", url: url, expectedTitle: "不同标题"))
        precondition(!target.isOpen("其他对话 - 项目 - Antigravity", expectedTitle: title))
        precondition(target.isOpen(page, expectedTitle: title))
        precondition(!target.isOpen(page, url: otherURL, expectedTitle: title))
        precondition(target.isOpen(page, expectedTitle: "复测「归属」…"))
    }
}
