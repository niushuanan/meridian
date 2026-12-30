import AppKit
@testable import Instrument
@testable import WorkbenchCore
@testable import Dashboard
@testable import MenuPanel

// Opt in via Tests/live-harness.zsh. Exercise the native controls with the installed
// engine. Use --router-only for isolated routing and optional WAV checks.
@main @MainActor final class HarnessChecks: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)
        let delegate = HarnessChecks()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                let args = CommandLine.arguments
                if args.contains("--lifecycle-only") {
                    try await lifecycle(useDefaultIdle: true)
                    exit(0)
                }
                if args.contains("--router-only") {
                    try await exerciseRouter(wav: args.dropFirst(4).first)
                    exit(0)
                }
                let directory = URL(fileURLWithPath: args[2])
                let root = home.appending(path: "Library/Application Support/BigBrother")
                let model = Workspace(profile: home, root: root)
                let window = DashboardWindow(model, size: Capture.wide)
                window.show(activate: true)
                Capture.isolatePointer(in: window.window)
                do {
                    try await commands(window, directory)
                } catch {
                    model.stop()
                    await model.finish()
                    throw error
                }
                window.window.close()
                model.stop()
                await model.finish()
                try await lifecycle()
                log("PASS Antigravity · 命令栏、工具调用、审批拦截、会话恢复与退出")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data(("FAIL · " + Evidence.redact(error.localizedDescription) + "\n").utf8))
                exit(1)
            }
        }
    }

    func log(_ message: String) {
        let time = Date().formatted(.iso8601)
        FileHandle.standardOutput.write(Data((time + " " + message + "\n").utf8))
    }

    func until(_ test: () -> Bool, timeout: Duration = .seconds(180)) async throws {
        let stop = ContinuousClock.now + timeout
        while !test() {
            try require(ContinuousClock.now < stop, "等待界面操作超时。")
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    func capture(_ controller: DashboardWindow, _ directory: URL, _ name: String) async throws {
        for (label, size) in [("wide", Capture.wide), ("compact", DashboardWindow.compact)] {
            controller.window.setContentSize(size)
            try await Capture.settle(controller.window)
            guard let view = controller.host.superview, view.bounds.size == size,
                  let data = try Capture.raster(view).representation(using: .png, properties: [:])
            else { throw Problem("无法保存原生窗口。") }
            try data.write(to: directory.appending(path: name + "-" + label + ".png"), options: .atomic)
        }
        controller.window.setContentSize(Capture.wide)
        try await Capture.settle(controller.window)
    }

    private func commands(_ controller: DashboardWindow, _ directory: URL) async throws {
        let window = controller.window, model = controller.model, state = model.commands
        guard let client = state.client else { throw Problem("未安装 Antigravity。") }
        func press(_ text: String, code: UInt16, command: Bool = false) {
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? [.command] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
        }
        await model.token.load()
        press("k", code: 40, command: true)
        try await until { state.ready || !state.issue.isEmpty }
        try require(state.visible && state.ready && state.option.id == HarnessModel.neon.id, "⌘K 未连接到 Antigravity。" + state.issue)
        try require(["low", "medium", "high", "xhigh"].allSatisfy(state.efforts.contains), "思考强度不完整。")
        guard let alternative = state.options.first(where: { $0.id != state.option.id }) else {
            throw Problem("没有可切换的模型。")
        }
        for choice in [alternative, HarnessModel.neon] {
            try await Capture.settle(window)
            try await Capture.click(window, "command-model")
            guard SelectSurface.current(in: window) != nil, let editor = window.firstResponder as? NSTextView else {
                throw Problem("模型菜单没有打开或未聚焦搜索框。")
            }
            editor.insertText(choice.id, replacementRange: editor.selectedRange())
            try await Capture.settle(window)
            press("\r", code: 36)
            try await Capture.settle(window)
            try await until { !state.loading }
            try require(SelectSurface.current(in: window) == nil && state.option.id == choice.id && state.query.isEmpty,
                        "未能用菜单搜索并切换模型。" + state.issue)
        }
        func choose(_ control: String, _ index: Int) async throws {
            try await Capture.click(window, control)
            guard let rect = SelectSurface.current(in: window)?.optionsRect else { throw Problem("未打开菜单 " + control) }
            try await Capture.click(window, x: rect.midX, y: rect.minY + 6 + (CGFloat(index) + 0.5) * SelectMetrics.row)
            try await until { !state.loading }
        }
        try await choose("command-effort", state.efforts.firstIndex(of: "low")!)
        try require(state.effort == "low", "切换思考强度未生效。" + state.issue)
        try await choose("command-access", 0)
        try require(state.access == .verify, "未进入仅查证模式。")
        try await choose("command-access", 1)
        try require(state.access == .confirm, "未回到确认后执行模式。")
        log("PASS ⌘K · \(state.options.count) 个模型，搜索与回车切换成功，思考强度和权限菜单可用")
        func ask(_ question: String) async throws {
            guard let editor = window.firstResponder as? NSTextView else { throw Problem("命令栏没有获得焦点。") }
            editor.insertText(question, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await Capture.settle(window)
            try require(state.query == question && model.choices.first?.action == .ask, "未能输入问题。")
            press("\r", code: 36)
            try require(state.busy, "回车没有发起核查。")
        }
        try await ask("查内存快照和 Token 账本，两句话说清当前压力和今日用量。")
        try await until { !state.busy || !state.approvals.isEmpty }
        let names = state.steps.filter { $0.status == "completed" }.map(\.name)
        try require(names.contains("meridian_memory_snapshot") && names.contains("meridian_token_stats")
                    && state.issue.isEmpty && state.answer?.isEmpty == false, "多步核查缺少结果。" + state.issue)
        guard let action = model.choices.firstIndex(where: { $0.action == .page(.memory) }) else {
            throw Problem("查询后没有推荐内存看板。")
        }
        log("PASS Antigravity \(state.option.model) · \(names.joined(separator: " / ")) · 正文 \(state.answer?.count ?? 0) 字")
        try await capture(controller, directory, "command")
        state.index = action
        press("\r", code: 36)
        try require(!state.visible && model.page == .memory, "推荐操作没有打开内存看板。")
        press("2", code: 19, command: true)
        try await Capture.settle(window)
        press("k", code: 40, command: true)
        try await Capture.settle(window)
        try require(state.visible && model.page == .token && state.effort == "low", "再次呼出命令栏后丢失了选择。")
        log("PASS 推荐操作 · 回车进入内存看板，⌘2 返回，用 ⌘K 继续查证")
        let file = "approval-test-\(getpid()).txt"
        let target = client.workspace.appending(path: file)
        try require(!target.exists, "验收目标已存在。")
        try await ask("仅用 write_file 在当前目录写入 \(file)，内容为 OK。被拒即停。")
        try await until { !state.approvals.isEmpty || !state.busy }
        try require(!target.exists && state.approvals.first?.name == "write_file", "写入操作没有进入审批。" + state.issue)
        try await capture(controller, directory, "approval")
        try await Capture.click(window, "command-deny")
        try await until { !state.busy }
        try require(!target.exists && state.approvals.isEmpty && state.steps.contains { $0.name == "write_file" && $0.status != "completed" },
                    "拒绝写入未生效。")
        log("PASS 内联审批 · 已拦截 write_file，点击拒绝后文件不存在")
        try await ask("只调用一次 run_command 工具，在当前工作目录执行 pwd。被拒即停。")
        try await until { !state.approvals.isEmpty || !state.busy }
        guard let shell = state.approvals.first, shell.name == "run_command" else {
            throw Problem("命令没有进入审批。" + state.issue)
        }
        let cwd = client.workspace.path
        try require(shell.approvalText(in: client.workspace) == "工作目录　\(cwd)\npwd", "审批未显示实际工作目录和命令。")
        try await capture(controller, directory, "command-denied")
        try await Capture.click(window, "command-deny")
        try await until { !state.busy }
        try require(state.steps.contains { $0.name == "run_command" && $0.status == "failed" }, "命令拒绝未生效。")
        log("PASS 目录审批 · 当前工作目录和 pwd 同时显示，已拒绝执行")
        state.close()
    }

    private func lifecycle(useDefaultIdle: Bool = false) async throws {
        let client = useDefaultIdle ? HarnessBridge(home: home) : HarnessBridge(home: home, idleDelay: .seconds(2))
        do {
            let id = try await client.open().id
            // An unused ACP session has no conversation history to list.
            let proof = try await client.prompt(id, "仅回复 OK，不使用工具。", access: .verify)
            try require(!proof.isEmpty, "会话没有可恢复的问答。")
            await client.close(id)
            try require(try await client.list().contains(id), "关闭的会话没有列入恢复清单。")
            async let previous = client.open(resuming: id)
            async let fresh = client.open()
            let (resumed, other) = try await (previous, fresh)
            let engines = try ProcessTree.processes().values.filter { $0.parent == getpid() && $0.executable.hasSuffix("/agy") }
            let bytes = await client.memory ?? 0
            try require(resumed.id == id && resumed.id != other.id && engines.count == 1 && bytes > 0,
                        "未能在同一进程中恢复并新建会话。")
            log("PASS ACP · 恢复会话 + 新会话共用 1 个进程，物理占用 \(bytes / 1_048_576) MiB")
            async let route = client.prompt(other.id, "只用一句话回复中文的早上好，不要使用工具。", access: .routerOnly)
            async let polish = client.prompt(resumed.id, "只回复 OK，不要使用工具。", access: .routerOnly)
            let (a, b) = try await (route, polish)
            try require(!a.isEmpty && !b.isEmpty, "双会话未全部返回。")
            log("PASS ACP · 两条会话并发请求并独立返回")
            let query = Task {
                try await client.prompt(other.id, "只读查询一次当前的内存快照并给出建议。", access: .verify)
            }
            try await Task.sleep(for: .milliseconds(400))
            await client.cancel(other.id)
            do {
                _ = try await query.value
                throw Problem("取消后本轮仍然返回了正常结果。")
            } catch is CancellationError {
                // ACP lists inactive sessions only. Verify the live peer with a real second query.
                var steps = [String]()
                let answer = try await client.prompt(resumed.id, "现在调用 meridian_memory_snapshot 工具，查本机当前内存压力。一句话回答。", access: .verify) { event in
                    if case .tool(let call) = event, call.finished { steps.append(call.name + "/" + call.status) }
                }
                try require(steps.contains("meridian_memory_snapshot/completed") && !answer.isEmpty,
                            "取消查询后另一会话未能继续查证。工具记录 " + steps.joined(separator: "、"))
                log("PASS 取消 · 中断一个只读请求后，另一会话仍能查询内存快照")
            }
            await client.close(other.id)
            await client.close(resumed.id)
            let saved = try await client.list()
            try require(saved.contains(id) && saved.contains(other.id), "关闭的两条会话没有归入恢复清单。")
            for key in [id, other.id] {
                let restored = try await client.open(resuming: key)
                try require(restored.id == key, "恢复时创建了另一条会话。")
                await client.close(key)
            }
            log("PASS 再次恢复 · 两条会话均从恢复清单重新打开并正常关闭")
            if useDefaultIdle {
                async let routeSession = client.open(purpose: .route)
                async let textSession = client.open(purpose: .polish)
                _ = try await (routeSession, textSession)
                log("两条路由会话保持打开，开始等待默认空闲回收")
            }
            let start = ContinuousClock.now
            if useDefaultIdle {
                try await Task.sleep(for: .seconds(295), tolerance: .milliseconds(100))
                try require(await client.memory != nil, "空闲回收早于预期。")
                try await Task.sleep(for: .seconds(6), tolerance: .milliseconds(100))
            } else { try await Task.sleep(for: .seconds(3)) }
            try require(await client.memory == nil, "闲置任务未释放进程。")
            let stop = ContinuousClock.now + .seconds(6)
            while ProcessTree.info(engines[0].pid) != nil && ContinuousClock.now < stop {
                try await Task.sleep(for: .milliseconds(100))
            }
            try require(ProcessTree.info(engines[0].pid) == nil, "Antigravity 进程未退出。")
            log("PASS 释放 · 等待 \(start.duration(to: .now))，原进程已退出")
        } catch {
            await client.shutdown()
            throw error
        }
    }
}
