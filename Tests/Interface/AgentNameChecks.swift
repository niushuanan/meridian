import AppKit
@testable import Dashboard
@testable import Instrument

extension InterfaceChecks {
    func checkAgentName(_ folder: URL?) async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        func snap(_ name: String) throws {
            if let folder, let frame = window.contentView?.superview { try Capture.save(frame, folder, name) }
        }
        func press(_ value: String, _ code: UInt16, command: Bool = false) async throws {
            NSApp.sendEvent(key(value, code: code, cmd: command, window))
            try await Capture.settle(window)
        }
        func edit(_ name: String) async throws {
            let row = try headerFrame(window, "page-\(Page.agent.rawValue)")
            try await Capture.click(window, x: row.midX, y: row.midY)
            try require(model.page == .agent && model.agentNameDraft == nil, "Single click must open the page")
            try await Capture.click(window, x: row.midX, y: row.midY, count: 2)
            guard let editor = window.firstResponder as? NSTextView,
                  Capture.frame(window, "agent-name-field") != nil else {
                throw Problem("No inline name editor, draft \(model.agentNameDraft != nil), key \(window.isKeyWindow)")
            }
            editor.selectAll(nil)
            editor.insertText(name, replacementRange: editor.selectedRange())
            try await Capture.settle(window)
            try require(model.agentNameDraft == name && model.agent.stage == .idle, "Name reached the prompt")
        }
        try require(model.agentName == "Super Agent", "Unexpected sample name")
        // Mount the board before renaming to exercise live updates on a retained page.
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        try await edit("小助手")
        try require(!model.shortcut(key("v", code: 9, cmd: true, window)), "Paste escaped the name editor")
        try snap("name-01-edit")
        try await press("\r", 36)
        try require(model.agentName == "小助手" && model.agentNameDraft == nil, "Return did not save the name")
        try snap("name-02-synced")
        try await edit("取消改名")
        try await press("\u{1b}", 53)
        try require(model.agentName == "小助手" && model.agentNameDraft == nil, "Escape committed a rename")
        try await edit("  晨晨  ")
        try await Capture.click(window, "page-\(Page.token.rawValue)")
        try require(model.agentName == "晨晨" && model.page == .token, "Leaving the field lost the name or click")
        try await press("\\", 42, command: true)
        try await Capture.click(window, "page-switcher")
        try require(SelectSurface.current(in: window) != nil, "Collapsed page switcher missing")
        try snap("name-03-switcher")
        try await press("\u{1b}", 53)
        try await press("k", 40, command: true)
        guard let query = window.firstResponder as? NSTextView else { throw Problem("Missing search field") }
        query.insertText("晨晨", replacementRange: query.selectedRange())
        try await Capture.settle(window)
        try require(model.choices.first?.title == "打开晨晨", "Command bar did not search by the new name")
        try snap("name-04-search")
        try await press("\r", 36)
        try require(model.page == .agent && !model.commands.visible, "Search did not reopen the agent")
        try await press("\\", 42, command: true)
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        try require(model.board.briefOpen, "Brief lost on a name change")
        if folder != nil { try await Task.sleep(for: .seconds(1)) } // Let the native scroll indicator fade.
        try snap("name-05-board")
        _ = try headerFrame(window, "晨晨 今日早报")
        _ = try headerFrame(window, "晨晨 · 03:00 巡检完成")
        try await Capture.click(window, ["收起看画布", "前一天", "board-quiet-collect"])
        try snap("name-06-collector")
        _ = try headerFrame(window, "晨晨 未在当日捕获明显异常或慢等待。")
        _ = try headerFrame(window, "选时段让 晨晨 巡检")
        print("PASS Agent name · double click, Return, Escape, blur, switcher, command search and live board titles")
    }
}
