import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension SettingsChecks {
    static func checkPublicTargets(_ data: Data) throws {
        typealias Row = [String: Any]
        let envelope = object(data)
        let config = envelope?["data"] as? Row ?? envelope
        guard let monitor = config?["monitor"] as? Row, let targets = monitor["targets"] as? [Row], !targets.isEmpty else {
            throw Problem("配置中没有监控环境")
        }
        for target in targets {
            try require(target.keys.sorted() == ["enabled", "id", "name", "source"], "公开环境配置带出了连接字段")
        }
        let text = String(decoding: data, as: UTF8.self)
        for value in ["node.fixture.invalid", "fixture-user", "fixture-key", "fixture-secret", "jump.fixture.invalid"] {
            try require(!text.contains(value), "配置备份带出了连接信息")
        }
    }

    static func checkBoardConnection(_ window: NSWindow, config: ConfigState, store: ConfigStore,
                                     work: URL) async throws -> MonitorTarget {
        let original = config.value.monitor.targets
        config.save { draft in
            for i in 1...6 {
                draft.monitor.targets.append(.init(id: "saved-\(i)", name: "历史环境 \(i)", enabled: false))
            }
        }
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        try await Capture.click(window, "monitor-add")
        guard let added = config.value.monitor.targets.last, !added.enabled, added.id != "saved-6",
              let root = window.contentView?.superview else { throw Problem("没有添加环境") }
        func key(_ name: String) -> String { "target-" + name + "-" + added.id }
        func frame(_ name: String) throws -> CGRect {
            guard let rect = Capture.frame(window, name) else { throw Problem("环境控件不可见 \(name)") }
            return rect
        }
        func field(_ name: String) async throws -> NSTextField {
            try await Capture.click(window, key(name))
            guard let editor = window.firstResponder as? NSTextView, let field = editor.delegate as? NSTextField,
                  field.focusRingType == .none else { throw Problem("无法编辑连接字段 \(name)") }
            return field
        }
        func edit(_ name: String, _ value: String, finish: Bool = false) async throws {
            let input = try await field(name)
            guard let editor = input.currentEditor() as? NSTextView else { throw Problem("连接输入框未取得焦点") }
            editor.selectAll(nil)
            editor.insertText(value, replacementRange: editor.selectedRange())
            if finish { return try await Capture.click(window, "board-env-done") }
            window.makeFirstResponder(nil)
            try await Capture.settle(window)
        }
        func saved() throws -> [String: Any] {
            let rows = object(try Data(contentsOf: store.monitorFile))?["targets"] as? [[String: Any]]
            guard let row = rows?.first(where: { $0.text("id") == added.id }) else { throw Problem("连接没有写入目标文件") }
            return row
        }
        func reopen() async throws {
            try require(Capture.frame(window, "board-env-manager") == nil, "点完成后无法退出环境设置")
            try await Capture.click(window, ["board-env-filter", "board-env-manage", key("config")])
        }

        let panel = try frame("board-env-manager")
        let list = try frame("board-env-list")
        try require(try panel.maxY < window.frame.height && panel.contains(frame("board-env-file")) &&
                    list.contains(frame(key("name"))) && list.contains(frame(key("editor"))) &&
                    Capture.frame(window, key("sshKey")) != nil && Capture.frame(window, key("password")) == nil,
                    "窄窗新增环境后未自动展开、滚到可见位置，或默认认证方式错误")
        try await edit("hosts", "node.fixture.invalid，backup.fixture.invalid")
        try await edit("user", "fixture-user")
        try await edit("port", "0")
        try require(try saved()["port"] == nil && Capture.frame(window, "board-env-error") != nil, "无效端口被接受")
        try await edit("port", "2222")
        try await edit("port", "abc")
        try await edit("sshKey", "~/.ssh/fixture-key")
        try await edit("jumpHost", "ops@jump.fixture.invalid")
        let row = try saved()
        try require(row["hosts"] as? [String] == ["node.fixture.invalid", "backup.fixture.invalid"] &&
                    row.text("user") == "fixture-user" && row.number("port") == 2222 &&
                    row.text("sshKey") == "~/.ssh/fixture-key" && row.text("jumpHost") == "ops@jump.fixture.invalid" &&
                    row["password"] == nil && Capture.frame(window, "board-env-error") == nil, "密钥连接未保存")
        try checkPublicTargets(Data(contentsOf: store.file))
        try checkPublicTargets(config.exportJSON() ?? Data())
        try Capture.save(root, work, "board-env-key-compact")

        try await edit("port", "65536", finish: true)
        try require(try saved().number("port") == 2222 && panel.contains(frame("board-env-error")) &&
                    frame("board-env-list").contains(frame(key("editor"))), "端口越界时点完成没有保留原值并完整显示表单和错误")
        try Capture.save(root, work, "board-env-port-error-compact")
        try await Capture.click(window, "board-env-done")
        config.save { $0.monitor.targets = original + [added] }
        window.setContentSize(Capture.wide)
        try await Capture.settle(window)
        try await reopen()
        for (name, value) in [("hosts", "node.fixture.invalid, backup.fixture.invalid"), ("user", "fixture-user"),
                              ("port", "2222"), ("sshKey", "~/.ssh/fixture-key"), ("jumpHost", "ops@jump.fixture.invalid")] {
            let input = try await field(name)
            try require(input.stringValue == value, "重新打开时未回显 \(name)")
        }
        try await Capture.click(window, "密码")
        try require(try saved().text("sshKey") == "~/.ssh/fixture-key", "仅切换认证选项就清除了密钥")
        try await edit("password", "fixture-secret", finish: true)
        try require(try saved().text("password") == "fixture-secret" && saved()["sshKey"] == nil, "切换认证后有凭据残留")
        try await reopen()
        let masked = try await field("password")
        try require(masked is NSSecureTextField && masked.stringValue == "fixture-secret", "密码没有以掩码回显")
        try await Capture.click(window, "显示密码")
        let visible = try await field("password")
        try require(!(visible is NSSecureTextField) && visible.stringValue == "fixture-secret", "无法查看已输入的密码")
        try await Capture.click(window, "隐藏密码")
        let hidden = try await field("password")
        try require(hidden is NSSecureTextField, "无法重新隐藏密码")
        window.makeFirstResponder(nil)
        try await Capture.settle(window)
        try Capture.save(root, work, "board-env-password-wide")
        try await Capture.click(window, key("config"))
        let connection = try store.monitorConnections(for: [added])[added.id]
        try require(Capture.frame(window, key("summary")) != nil && Capture.frame(window, key("editor")) == nil &&
                    connection?.summary == "fixture-user@node.fixture.invalid:2222 等 2 台 · 密码", "折叠后的连接摘要错误")
        try await edit("name", "主站", finish: true)
        try require(!config.error.isEmpty && Capture.frame(window, "board-env-error") != nil, "点完成吞掉了环境重名错误")
        try await edit("name", "备用站")
        try checkPublicTargets(Data(contentsOf: store.file))
        try checkPublicTargets(config.exportJSON() ?? Data())
        print("PASS Board environments · compact scroll, SSH key, masked password, reload and private fields")
        return added
    }
}
