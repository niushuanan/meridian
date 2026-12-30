import AppKit
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

// Only the ACP executable and its login come from the host. The CLI, scope, projects,
// desktop history, feedback and search database belong to this disposable profile.
private struct RouterDemo {
    let root: URL
    var cli: URL { root.appending(path: "router-cli") }
    var map: URL { RouterMap(profile: root).file }

    func prepare() throws {
        let fm = FileManager.default
        func write(_ path: String, _ text: String) throws {
            let file = root.appending(path: path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        guard let engine = ConfigDetect(profile: home).executable(ConfigDetect.agy.command[0]) else {
            throw Problem("找不到可用的 ACP 命令。")
        }
        let local = Bundle.main.executableURL!.deletingLastPathComponent().appending(path: "meridian")
        try require(local.exists, "请通过 live-harness.zsh 启动工作区内的命令行。")
        try write("router-cli", """
            #!/bin/zsh -f
            export MERIDIAN_TEST_HOME="${0:A:h}"
            exec "${0:A:h}/cli" "$@"
            """)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        try fm.createSymbolicLink(at: root.appending(path: "cli"), withDestinationURL: local)
        try write("drift/README.md", "# 潮汐镜\n桌面性能分析工具。菜单栏展示进程耗电量，采样后在能耗趋势和内存看板回看。")
        try write("drift/Sources/StatusBar.swift", """
            import SwiftUI
            struct StatusBar: View {
                var body: some View { Label("琥珀云", systemImage: "cloud") }
            }
            """)
        try write("grove/README.md", "# 梧桐间\n企业协作网站。员工可预约会议室、邀请访客、核对报销和查看订单。")
        try write("grove/src/Desk.tsx", """
            export function Desk({ available }: { available: boolean }) {
                return available ? <button>预订</button> : <p>RAVEN_4817</p>
            }
            """)
        try write("ridge/README.md", "# 岩鹭\n训练图像分类模型的命令行工具。管理标注数据集、保存检查点、复现实验并评估分类精度。")
        try write("ridge/train.py", """
            def accuracy(expected, labels):
                return sum(a == b for a, b in zip(expected, labels)) / len(expected)
            """)
        let histories = [
            ("visitor-night", "grove", "门禁过期", "访客二维码跨过零点就打不开了，值夜班的来宾进不来。", "已复现，准备调整通行码有效期。"),
            ("idle-sample", "drift", "曲线缺口", "睡眠唤醒以后进程采样曲线空了一截。", "需要验证恢复计时器。")
        ]
        for (id, _, _, question, reply) in histories {
            try write(".codex/rollout-\(id).jsonl", """
                {"payload":{"type":"user_message","message":"\(question)"}}
                {"payload":{"type":"agent_message","phase":"final_answer","message":"\(reply)"}}

                """)
        }
        var db: OpaquePointer?
        guard sqlite3_open(root.appending(path: ".codex/state_5.sqlite").path, &db) == SQLITE_OK else {
            throw Problem("无法创建临时历史。")
        }
        defer { sqlite3_close(db) }
        func execute(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Problem(String(cString: sqlite3_errmsg(db))) }
        }
        try execute("""
            CREATE TABLE threads(id PRIMARY KEY, updated_at_ms, cwd, name, title, rollout_path, first_user_message,
                preview DEFAULT 'active', attached_thread_parent_id, source DEFAULT 'vscode', thread_source, archived DEFAULT 0);
            """)
        let stamp = Int(Date.now.addingTimeInterval(-30 * 86400).timeIntervalSince1970 * 1000)
        for (id, folder, title, _, _) in histories {
            let path = root.path.replacingOccurrences(of: "'", with: "''")
            try execute("""
                INSERT INTO threads(id,updated_at_ms,cwd,title,rollout_path) VALUES
                ('\(id)',\(stamp),'\(path)/\(folder)','\(title)','\(path)/.codex/rollout-\(id).jsonl');
                """)
        }
        var provider = ConfigDetect.agy
        provider.command[0] = engine.path
        let config = try ConfigStore(profile: root).update {
            $0.runtime.providers = [provider]
            $0.runtime.defaultProvider = provider.id
            $0.agents = WorkClient.builtins.filter(\.canDispatch)
            $0.routing.defaultAgentID = "antigravity"
            $0.routing.contextSources = ["codex"]
            $0.projects = [.init(id: "drift", name: "潮汐镜", aliases: ["桌面探针"]),
                           .init(id: "grove", name: "梧桐间", aliases: ["协作站"]),
                           .init(id: "ridge", name: "岩鹭", aliases: ["训练营"])]
            $0.workspaces = $0.projects.map { .init(id: $0.id, path: "~/" + $0.id, name: $0.name, projectID: $0.id) }
        }
        WorkbenchConfig.present(config)
    }
}

private struct Trial {
    let name, text, folder: String
    var cue = RouteCue()
    var conversation = ""
    var client = ""
    var mode = ""
    var probe = false
    var polish = false
    var correction = false
}

extension HarnessChecks {
    func exerciseRouter(wav: String?) async throws {
        let demo = RouterDemo(root: FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: demo.root) }
        try demo.prepare()
        let bridge = HarnessBridge(home: demo.root, cli: demo.cli)
        do {
            try await evaluate(demo, bridge: bridge, wav: wav)
        } catch {
            await bridge.shutdown()
            throw error
        }
        await bridge.shutdown()
        try require(await bridge.memory == nil, "路由验收结束后仍有基座进程。")
    }

    private func evaluate(_ demo: RouterDemo, bridge: HarnessBridge, wav: String?) async throws {
        let cueTimings = (0..<11).map { _ in
            let began = ContinuousClock.now
            let foreground = NSWorkspace.shared.frontmostApplication
            let captured = ContinuousClock.now
            _ = RouteCue(page: "能耗趋势", windowVisible: true, foregroundPID: foreground?.processIdentifier,
                         frontmostApp: foreground?.localizedName ?? "")
            return (began.duration(to: captured), captured.duration(to: .now))
        }
        log("前台线索 · 首次获取前台对象 \(cueTimings[0].0)，11 次中位数 \(cueTimings.map(\.0).sorted()[5])，首次解析应用名 \(cueTimings[0].1)")
        let cold = await ContextSnapshot.capture(profile: demo.root)
        try require(cold.index.projects.count == 3, "冷启动时只有 \(cold.index.projects.count) 个项目。")
        try require(!demo.map.exists, "冷启动不应写入索引。")
        try require(cold.index.prefix.contains("桌面性能分析"),
                    "首次启动缺少本地画像 \(cold.index.projects.map { $0.summary.rendered })。")
        let meter = Task {
            var peak: UInt64 = 0
            while !Task.isCancelled {
                if let bytes = await bridge.memory { peak = max(bytes, peak) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            return peak
        }
        defer { meter.cancel() }
        let start = ContinuousClock.now
        let sync = RoomSummarizer(profile: demo.root, bridge: bridge)
        let progress = try await sync.sync(backfill: true, profilesOnly: false)
        try require(progress.profilesUpdated == 3 && progress.updated == 2 && progress.failures == 0,
                    "未完成三份画像和两条历史摘要，成功 \(progress.profilesUpdated) / \(progress.updated)，失败 \(progress.failures)。")
        let snapshot = await ContextSnapshot.capture(profile: demo.root)
        func summary(_ folder: String) -> String {
            snapshot.index.projects.first { $0.source.name == folder }?.summary.rendered ?? ""
        }
        try require(["能耗", "耗电", "进程"].contains(where: summary("drift").contains) && !summary("drift").contains("会议")
                    && summary("grove").contains("会议") && !summary("grove").contains("能耗") && summary("ridge").contains("训练"),
                    "并行生成的项目画像有遗漏或串入了其他项目。")
        let summaries = snapshot.candidates.filter { !$0.isNew }
        let visitor = summaries.first { $0.conversationId == "visitor-night" }?.fullSummary ?? ""
        let sample = summaries.first { $0.conversationId == "idle-sample" }?.fullSummary ?? ""
        try require(visitor.contains("访客") && !visitor.contains("采样") && sample.contains("采样") && !sample.contains("访客"),
                    "两条历史摘要的归属有误。")
        try require(!snapshot.index.prefix.contains("琥珀云") && !snapshot.index.prefix.contains("RAVEN_4817"),
                    "待查证的细节已经出现在项目画像里。")
        let completed = ContinuousClock.now
        let stable = try await sync.sync(backfill: true, profilesOnly: false)
        try require(stable.profilesUpdated == 0 && stable.updated == 0 && stable.failures == 0, "无变更时重复生成了摘要。")
        log("PASS 同步 · 3 份画像，2 条独立旧对话，首次 \(start.duration(to: completed))，增量复查无更新 \(completed.duration(to: .now))")
        let router = QuickRouter(bridge: bridge)
        await router.prepare(snapshot: snapshot)
        let cue = RouteCue(page: "能耗趋势", windowVisible: true, foregroundPID: ProcessInfo.processInfo.processIdentifier,
                           frontmostApp: "潮汐镜")
        let trials = [
            Trial(name: "陌生图标", text: "那个叫“琥珀云”的图标怎么成了一块白板？帮我看看。", folder: "drift", probe: true),
            Trial(name: "跨仓歧义", text: "列表往下翻两下又跳回头了，怎么回事啊？", folder: ""),
            Trial(name: "当前页面", text: "这个页面太卡了，想办法让它顺一点。", folder: "drift", cue: cue),
            Trial(name: "口述压过前台", text: "给岩鹭加个混淆矩阵，我想看哪些类别最容易认错。", folder: "ridge", cue: cue),
            Trial(name: "模糊续聊", text: "上回说临时来的人过了夜进不去，那个码扫不开，后来修到哪了？接着那条说。", folder: "grove",
                  conversation: "visitor-night"),
            Trial(name: "同仓新需求", text: "梧桐间里能不能拖一段空档就订好会议室？给它加个周视图吧。", folder: "grove"),
            Trial(name: "指定接收端", text: "让 Codex 给桌面探针想想怎么导出能耗报告，先只给方案，别改代码。", folder: "drift",
                  client: "codex", mode: "plan"),
            Trial(name: "改口和保留", text: "梧桐间开个新对话，把退款按钮改成红色，啊不对，改蓝色。订单页保留绿色。", folder: "grove",
                  mode: "execute", polish: true),
            Trial(name: "内部错误码", text: "又弹出 RAVEN_4817 了，这个是哪里报出来的？", folder: "grove", probe: true),
            Trial(name: "改选别称", text: "水母，想在那边做个前后两版对比的入口。", folder: "ridge", correction: true),
            Trial(name: "无关问题", text: "协作站给财务加一个批量核对报销单的功能。", folder: "grove"),
            Trial(name: "改口后执行", text: "接着 Codex 那条访客码过期的对话，先出方案，算了，直接修吧。", folder: "grove",
                  conversation: "visitor-night", client: "codex", mode: "execute")
        ]

        var times = [Int](), successes = 0, failed = [String]()
        var draftStart: Duration?
        for trial in trials {
            if trial.correction {
                let choices = snapshot.candidates.filter { $0.isNew && $0.client == .codex }
                guard let wrong = choices.first(where: { $0.folderName == "drift" }),
                      let chosen = choices.first(where: { $0.folderName == "ridge" }) else { throw Problem("缺少可改选目录。") }
                let plan = RoutePlan(choices: [RouteChoice(wrong), RouteChoice(chosen)], matched: true)
                for _ in 0..<2 {
                    RouterFeedback(plan: plan, spoken: "").record(profile: demo.root, target: chosen, prompt: "水母 那边看一下")
                }
                try require(!snapshot.clues(for: trial.text).memory.isEmpty, "没有召回人工改选的别称。")
            } else {
                try require(snapshot.clues(for: trial.text).memory.isEmpty, "无关内容命中了历史改选。")
            }
            let began = ContinuousClock.now
            var issue = ""
            async let route = router.route(trial.text, snapshot: snapshot, cue: trial.cue) { message in issue = message }
            var edited = true
            if trial.polish {
                let text = await router.polish(trial.text, snapshot: snapshot) { _ in
                    if draftStart == nil { draftStart = began.duration(to: .now) }
                }
                edited = draftStart != nil && text.contains("蓝") && text.contains("绿") && text.contains("订单")
                    && !text.contains("红")
            }
            let plan = await route
            let ms = milliseconds(began.duration(to: .now))
            times.append(ms)
            let top = plan.choices.first
            let pick = top?.target
            let folders = plan.candidates.map(\.folderName)
            let spread = folders.contains { $0 != folders.first }
            let target = trial.folder.isEmpty ? (spread && plan.uncertain) :
                (pick?.folderName == trial.folder && pick?.conversationId == trial.conversation)
            let tools = plan.tools.joined(separator: ",")
            let verified = plan.tools == ["meridian_probe_workspace"] && top?.evidenceTier == .verified
            let ok = issue.isEmpty && plan.matched && plan.candidates.count == 3 && !plan.title.isEmpty &&
                !(top?.reason.isEmpty ?? true) && !(pick?.topic.isEmpty ?? true) && target && edited &&
                (trial.client.isEmpty || pick?.client.rawValue == trial.client) && (trial.mode.isEmpty || plan.mode == trial.mode) &&
                (trial.probe ? verified : plan.tools.isEmpty)
            if ok { successes += 1 } else { failed.append(trial.name) }
            let action = pick?.isNew == true ? "new" : "send/\(pick?.conversationId ?? "-")"
            let label = "\(pick?.client.rawValue ?? "-") \(folders.first ?? "-") \(action) \(plan.mode)"
            let tier = top?.evidenceTier.rawValue ?? "-"
            log("\(ok ? "PASS" : "FAIL") \(trial.name) · \(ms) ms · \(label) · \(tier) · \(tools.isEmpty ? "0 工具" : tools) · \(folders.joined(separator: "/"))")
            log("  \(pick?.topic ?? "") · \(top?.reason ?? "") \(issue)")
            if trial.polish { log("  润色首字 \(draftStart.map(milliseconds) ?? -1) ms · 改口与保留 \(edited)") }
        }
        let engines = try ProcessTree.processes().values.filter { $0.parent == getpid() && $0.executable.hasSuffix("/agy") }
        meter.cancel()
        let footprint = await meter.value / 1_048_576
        let bytes = FileStamp(demo.map)?.size ?? 0
        let median = times.sorted()
        let p50 = (median[(times.count - 1) / 2] + median[times.count / 2]) / 2
        log("结果 \(successes)/\(times.count) · P50 \(p50) ms · 最大 \(median.last!) ms · ACP \(engines.count) 个，采样最高 \(footprint) MiB · map.sqlite \(bytes) B")
        try require(engines.count == 1 && footprint > 0 && bytes > 0, "缺少单进程或索引体积证据。")
        if let wav {
            let clip = try Data(contentsOf: URL(fileURLWithPath: wav))
            let audio = VoiceAudio(data: clip, format: .wav, duration: Double(max(0, clip.count - 44)) / 32_000)
            let began = ContinuousClock.now
            async let route = router.route("", snapshot: snapshot, audio: audio)
            let phrase = await router.polish("", snapshot: snapshot, audio: audio)
            let plan = await route
            try require(["退款", "订单", "蓝", "绿"].allSatisfy(phrase.contains) && !phrase.contains("红"),
                        "音频识别没有保留两个页面及最终指定颜色。")
            try require(plan.matched && plan.candidates.first?.folderName == "grove" && plan.candidates.first?.isNew == true,
                        "纯音频输入没有识别出财务订单所在的项目。")
            log("PASS WAV · 纯音频路由到 grove 新对话，同时保留退款和订单各自的颜色。双路耗时 \(began.duration(to: .now))")
        }
        try require(failed.isEmpty, "路由场景未通过 " + failed.joined(separator: "、"))
    }

    private func milliseconds(_ duration: Duration) -> Int {
        let value = duration.components
        return Int(value.seconds) * 1000 + Int(value.attoseconds / 1_000_000_000_000_000)
    }
}
