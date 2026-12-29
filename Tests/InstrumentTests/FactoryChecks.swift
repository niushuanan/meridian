import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testFactory() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        let ledger = FactoryLedger(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        equal(try ledger.histories().count, 0)
        precondition(!ledger.directory.exists)
        let failed = FactoryLedger(root: root.appending(path: "first-write"))
        try FileManager.default.createDirectory(at: failed.directory, withIntermediateDirectories: true)
        try Data().write(to: failed.file)
        equal(try failed.histories().count, 0)
        equal(try failed.active(), [])
        do {
            try failed.append(WorkUpdate())
            preconditionFailure("Incomplete first update should fail")
        } catch is Problem {}
        precondition((FileStamp(failed.file)?.size ?? 0) > 0)
        equal(try failed.histories().count, 0)
        equal(try failed.active(), [])
        var first = WorkUpdate()
        first.project = "交班体验"
        first.title = "整理门店访谈"
        first.client = .antigravity
        first.conversation = "A-11"
        first.conversationTitle = "交班问题 · 店长访谈"
        first.step = "访谈"
        first.note = "先听听店长的说法。"
        let request = first
        async let a = ledger.append(request)
        async let b = ledger.append(request)
        let (one, two) = try await (a, b)
        equal(one.taskID, two.taskID)
        let fm = FileManager.default
        for (url, mode) in [(ledger.directory, 0o700), (ledger.file, 0o600)] {
            let attrs = try fm.attributesOfItem(atPath: url.path)
            equal((attrs[.posixPermissions] as? NSNumber)?.intValue, mode)
        }
        var next = WorkUpdate()
        next.id = one.taskID
        next.client = .codex
        next.conversation = "C-22"
        next.step = "梳理"
        next.progress = 50
        next.note = "补上晚班同事的意见。"
        next.outcome = .rejected
        try ledger.append(next)
        first.client = nil
        first.step = "试点"
        first.state = .needsYou
        first.ask = "先试一家店吗？"
        first.conversationTitle = nil
        let resumed = try ledger.append(first)
        equal(resumed.taskID, one.taskID)
        equal(resumed.source.title, request.conversationTitle)
        equal(try ledger.active().first?.headline, first.ask)
        let book = try FactorySnapshot(ledger.histories())
        equal(book.tasks.count, 1)
        equal(book.tasks.first?.sources.map(\.client), [.antigravity, .codex])
        equal(book.tasks.first?.steps.map(\.outcome), [.done, .rejected, .waiting])
        equal(book.tasks.first?.latest.progress, 50)
        equal(book.feed.count, 4)
        var done = WorkUpdate()
        done.state = .done
        done.id = one.taskID
        done.note = "确认过啦。"
        done.deliverable = "交班清单"
        let saved = try ledger.append(done, closing: true)
        equal(saved.progress, 100)
        equal(saved.ask, "")
        equal(try ledger.append(done, closing: true).id, saved.id)
        equal(try ledger.active(), [])
        let reopened = try ledger.append(request)
        precondition(reopened.taskID != one.taskID)
        equal(try ledger.histories().count, 2)
        var finish = WorkUpdate()
        finish.id = reopened.taskID
        finish.outcome = .done
        let step = try ledger.append(finish)
        done.id = reopened.taskID
        let end = try ledger.append(done, closing: true)
        let closed = WorkItem([reopened, step, end])
        equal(closed?.steps.count, 1)
        equal(closed?.steps.first?.end, step.date)
        try testMedia(request, root: root.appending(path: "media-checks"))
        try testWorkTitles(request)
        try testStages(request)
        try testLegacyStages(request, root: root.appending(path: "legacy"))
        try testProjects(request, root: root.appending(path: "projects"))
        try testWindows(request)
        print("PASS Factory · empty file and first failure, concurrent reuse, private writes, two clients, return, daily history, seven-day comparison")
    }

    private func testWorkTitles(_ request: WorkUpdate) throws {
        let conversation = "定时任务与 Skill 创建流程优化"
        let chain = "重塑定时任务（AI+手动）+Skill 首页胶囊创建+知识库范围收紧"
        for title in ["飞书机器人企业归属校验与跨租户拦截", "Bloub 3.0 动态姿态与灵动交互升级",
                      "定时任务（AI+手动）重构", "Meridian V8 时间线与工厂总览", "首页+帮助页",
                      "Fix UTC+8 report timestamps", "Support iOS 18+ device notifications",
                      "AI ＋ 统一工作台所有任务卡片的字号与行距并保留快捷键", "修复跨时区报表时间戳并保留源文件的时间格式 + QA",
                      "优化定时任务(AI+手动)的执行时间选择和重复运行提示",
                      "恢复 C++ 工具链在多项目工作区中自动识别头文件的能力"] {
            equal(WorkTitle.preferred(title, conversationTitle: conversation), title)
        }
        equal(WorkTitle.preferred(chain, conversationTitle: conversation), conversation)
        equal(WorkTitle.preferred(chain, conversationTitle: "基于 MR678"), "重塑定时任务（AI+手动）")
        equal(WorkTitle.preferred("【Limix】修复门店筛选"), "修复门店筛选")
        equal(WorkTitle.preferred("【派单】修复审批页标题截断"), "修复审批页标题截断")
        equal(WorkTitle.preferred("【飞书】修复机器人授权"), "修复机器人授权")
        equal(WorkTitle.preferred("【本次任务目标：修复机器人授权】先看复现步骤"), "修复机器人授权")
        equal(WorkTitle.preferred("【本次任务目标】修复机器人授权"), "修复机器人授权")
        equal(WorkTitle.preferred("## 8.0 标题与徽标对齐"), "8.0 标题与徽标对齐")
        equal(WorkTitle.preferred("1. 先读源码\n2) 保留改动\n3、再核验\n## 8.0 标题与徽标对齐"), "8.0 标题与徽标对齐")
        equal(WorkTitle.preferred("帮我做一轮独立只读 Fresh-Eyes 复审\n## 审查对象与产品目标\n交付总览"), "交付总览独立复审")
        equal(WorkTitle.preferred("【科目一二升级独立只读复审｜只抓真问题】"), "科目一二升级独立复审")
        equal(WorkTitle.preferred("【测试站排班】修复门店筛选"), "修复门店筛选")
        equal(WorkTitle.preferred("## 任务目标：\n修复审批页标题截断"), "修复审批页标题截断")
        equal(WorkTitle.preferred("""
        【代码与工程硬红线（最高优先级）】1) 先读源码
        【云效 CI 合入列车占用中】暂缓 push
        【并发重叠提醒】
        - 保留其他任务的改动
        【本次任务目标：修复审批页标题截断】
        """), "修复审批页标题截断")
        for prefix in ["帮我做一轮独立只读代码复审（不改文件）。", "帮我做一轮轻量独立只读复审", "请做一次快速独立只读代码复审",
                       "请做一轮 Fresh-Eyes 独立只读代码复审"] {
            equal(WorkTitle.preferred(prefix + "\n【任务目标：定时任务重构】"), "定时任务重构独立复审")
            equal(WorkTitle.preferred(prefix, conversationTitle: conversation), conversation)
        }

        var input = request
        input.title = "【本次任务目标：整理门店访谈】"
        let event = try input.event(after: [], at: Date())
        equal(event.title, "整理门店访谈")
        equal(event.source.title, request.conversationTitle)
        var update = WorkUpdate()
        update.conversationTitle = conversation
        for dirty in ["【云效 CI 合入列车占用中】", "【任务目标：另一个话题】", "新对话", "Codex a1b2c3d4", "## 任务目标：", chain] {
            update.title = dirty
            equal(try update.event(after: [event], at: Date()).title, event.title)
        }
        update.title = "整理店长访谈纪要"
        equal(try update.event(after: [event], at: Date()).title, update.title)

        // Read an older event without rewriting its recorded title or its deep-link metadata.
        let json = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        let legacy = json.replacingOccurrences(of: event.title, with: input.title!)
        let stored = try JSONDecoder().decode(WorkEvent.self, from: Data(legacy.utf8))
        equal(WorkItem([stored])?.title, event.title)
        equal(stored.title, event.title)
        equal(stored.source, event.source)
        print("PASS Titles · labels, explicit topics, Fresh-Eyes, numbered lists, versions, UTC+8, handoffs and legacy display")
    }

    private func testStages(_ request: WorkUpdate) throws {
        let labels = ["设计开发", "自检复审", "部署上线", "实测验收", "确认拍板", "送审预检", "合入交付", "外轨"]
        let old = ["改代码", "本机轻检", "热修测试站", "验收录屏", "确认拍板", "东京预检", "CI 合入", "外轨"]
        equal(WorkStage.allCases.map(\.label), labels)
        equal(WorkStage.allCases.map(\.rawValue), ["code", "check", "deploy", "verify", "ok", "tokyo", "ci", "other"])
        equal(WorkStage.allCases.map(\.hint), ["调研、UI 与代码", "单测与独立复审", "测试站、装包与主站", "录屏、实拍与核验",
                                            "等你确认", "东京 5 项", "串行合入与发布", "汇报与日常事务"])
        for (index, stage) in WorkStage.allCases.enumerated() {
            equal(WorkStage(input: stage.rawValue), stage)
            equal(WorkStage(input: index == 7 ? "外轨" : "0\(index + 1)"), stage)
            equal(WorkStage(input: labels[index]), stage)
            equal(WorkStage(input: old[index]), stage)
        }
        equal(WorkStage(input: "CI合入"), .ci)
        equal(WorkStage(input: "08"), nil)
        let now = Date()
        func event(_ history: [WorkEvent], _ minute: Int, _ step: String? = nil,
                   _ stage: WorkStage? = nil, state: WorkState = .working) throws -> WorkEvent {
            var update = history.isEmpty ? request : WorkUpdate()
            update.step = step
            update.stage = stage
            update.state = state
            return try update.event(after: history, at: now.addingTimeInterval(TimeInterval(minute * 60)))
        }
        let code = try event([], 0, "改代码")
        let interview = try event([], 0, "访谈")
        equal(try event([], 0, "整合入职访谈记录").stage, .other)
        for step in ["合入", "CI合入", "CI 合入", "合入主干", "合入 main", "MR 合入", "合入代码", "云效 CI", "CI 合并"] {
            equal(try event([], 0, step).stage, .ci)
        }
        for item in [code, interview] {
            var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as! [String: Any]
            json.removeValue(forKey: "stage")
            json.removeValue(forKey: "media")
            let legacy = try JSONSerialization.data(withJSONObject: json)
            equal(try JSONDecoder().decode(WorkEvent.self, from: legacy), item)
        }
        equal(try event([interview], 1, "东京访谈", state: .needsYou).stage, .other)
        for (stage, steps) in [(WorkStage.code, ["调研", "定方案", "页面设计", "调整 UI", "写代码"]),
                               (.check, ["独立复审"]), (.deploy, ["主站上线", "装包", "测试站", "发布到测试站"]),
                               (.verify, ["实拍", "线上核验", "测试站验收"]), (.ci, ["发布新版本"])] {
            for step in steps { equal(try event([], 0, step).stage, stage) }
        }
        equal(try event([code], 1, "类型检查", .deploy, state: .needsYou).stage, .ok)
        equal(try event([code], 1, "录屏验收", state: .needsYou).stage, .ok)
        equal(try event([code], 1, "外轨").stage, .code)
        equal(try event([code], 1, nil, .other, state: .needsYou).stage, .other)
        var ask = WorkUpdate()
        ask.ask = "可以送审了吗？"
        ask.stage = .verify
        equal(try ask.event(after: [interview], at: now).stage, .ok)
        let waiting = try ask.event(after: [code], at: now)
        equal(waiting.state, .needsYou)
        equal(waiting.stage, .ok)
        ask.ask = nil
        equal(try ask.event(after: [waiting], at: now).stage, .ok)
        for stage in [WorkStage.tokyo, .ci] {
            let late = try event([], 0, nil, stage)
            equal(try event([late], 1, "解冲突", .code).stage, stage)
            equal(try event([late], 1, "重跑单测").stage, stage)
            equal(try event([late], 1, "重跑单测", state: .blocked).stage, stage)
            equal(try event([late], 1, nil, .ci).stage, .ci)
            var fix = WorkUpdate()
            fix.stage = .check
            equal(try fix.event(after: [late], at: now).stage, stage)
            fix.rework = true
            equal(try fix.event(after: [late], at: now).stage, .check)
            fix.rework = false
            fix.outcome = .rejected
            fix.stage = .code
            equal(try fix.event(after: [late], at: now).stage, .code)
        }
        equal(try event([code], 1, "调间距").stage, .code)
        let decision = try event([code], 1, state: .needsYou)
        equal(decision.stage, .ok)
        equal(decision.step, "确认拍板")
        var history = [code]
        history.append(try event(history, 3, "调间距"))
        history.append(try event(history, 10, "类型检查"))
        history.append(try event(history, 15, "类型检查", .code))
        history.append(try event(history, 21, nil, .ci))
        let runs = WorkItem(history)!.visits
        equal(runs.map(\.stage), [.code, .check, .code, .ci])
        equal(StageVisit.average(.code, in: runs), 480)
        equal(StageVisit.average(.check, in: runs), 300)
        equal(StageVisit.average(.ci, in: runs), nil)
        history.append(try event(history, 23, state: .done))
        let finished = WorkItem(history)!.visits
        equal(StageVisit.average(.ci, in: finished), 120)
        equal(finished.last?.seconds(at: now.addingTimeInterval(2400)), 120)
        print("PASS Stages · current and legacy labels, decisions, late-stage checks, rework and completed durations")
    }

    private func testLegacyStages(_ request: WorkUpdate, root: URL) throws {
        let ledger = FactoryLedger(root: root)
        var start = request
        start.id = "a"
        start.step = "改代码"
        try ledger.append(start)
        var edit = WorkUpdate()
        edit.id = start.id
        edit.step = "调间距"
        try ledger.append(edit)
        start.id = "b"
        start.step = "整合入职访谈记录"
        try ledger.append(start)

        // Recreate pre-stage JSON in the private fixture, with one minute between reports.
        var db: OpaquePointer?
        equal(sqlite3_open(ledger.file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let legacy = "UPDATE events SET body=json_set(json_remove(body,'$.stage','$.media'),'$.date',seq*60)"
        equal(sqlite3_exec(db, legacy, nil, nil, nil), SQLITE_OK)
        let histories = try ledger.histories()
        equal(histories.map { $0.map(\.stage) }, [[.code, .code], [.other]])
        equal(try ledger.active(), histories.compactMap(\.last).sorted(by: WorkEvent.attention))
        edit.step = nil
        edit.note = "留白已经调好了。"
        equal(try ledger.append(edit).stage, .code)
        edit.state = .needsYou
        edit.step = "等确认"
        try ledger.append(edit)
        equal(sqlite3_exec(db, legacy, nil, nil, nil), SQLITE_OK)
        let visits = WorkItem(try ledger.histories()[0])!.visits
        equal(visits.map(\.stage), [.code, .ok])
        equal(StageVisit.average(.code, in: visits), 240)
        edit.stage = .other
        edit.step = "改代码"
        try ledger.append(edit)
        equal(try ledger.histories()[0].last?.stage, .other)
        equal(try ledger.active().first?.stage, .other)
        let aliases = """
            UPDATE events SET project=' LiMiX-MoNo ' WHERE task='a';
            UPDATE events SET project='limix', conversation='handoff' WHERE seq=(SELECT max(seq) FROM events);
            UPDATE events SET body=json_set(body,'$.project',project,'$.source.conversation',conversation);
            """
        equal(sqlite3_exec(db, aliases, nil, nil, nil), SQLITE_OK)
        let book = try FactorySnapshot(ledger.histories())
        equal(book.items(project: "LIMIX").map(\.id), ["a"])
        equal(book.projects.count, 2)
        var resume = request
        resume.project = "Limix"
        let resumed = try ledger.append(resume)
        equal(resumed.taskID, "a")
        equal(resumed.project, "Limix")
        print("PASS Legacy ledger · stage inference, explicit other, project aliases across handoffs and task boundaries")
    }

    private func testWindows(_ request: WorkUpdate) throws {
        let now = Date(timeIntervalSince1970: 1_798_170_120)
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let day = DigestWindow(.day, now: now, timeZone: zone)
        equal(day.key, "day-2026-12-25")
        equal(day.shifted(by: -1).end, day.start)
        equal(DigestWindow(.week, now: now, timeZone: zone).stamp(
            DigestWindow(.week, now: now, timeZone: zone).start), "12/21")
        equal(DigestWindow(.month, now: now, offset: -1, timeZone: zone).key, "month-2026-11")
        var question = request
        question.state = .needsYou
        question.ask = "试点门店定下来了吗？"
        let before = try question.event(after: [], at: day.start.addingTimeInterval(-600))
        var done = WorkUpdate()
        done.state = .done
        done.client = .codex
        done.conversation = "C-22"
        done.rework = true
        done.deliverable = "试点清单"
        let after = try done.event(after: [before], at: day.start)
        let older = try done.event(after: [request.event(after: [], at: now.addingTimeInterval(-9 * 86400))],
                                   at: now.addingTimeInterval(-8 * 86400))
        let other = try request.event(after: [], at: now.addingTimeInterval(-4200))
        done.rework = false
        let book = FactorySnapshot([[before, after], [older], [other, try done.event(after: [other], at: now)]])
        let yesterday = book.summary(day.shifted(by: -1), project: "")
        equal(yesterday.first?.state, .needsYou)
        equal(yesterday.first?.deliverable, "")
        equal(yesterday.first?.sources.map(\.client), [.antigravity])
        let today = book.summary(day, project: request.project!)
        equal(today.count, 2)
        equal(today.last?.sources.map(\.client), [.codex, .antigravity])
        equal(today.last?.events.count, 1)
        equal(book.recent(.rolling(hours: 1, now: now), project: "").count, 1)
        equal(book.recent(.rolling(hours: 3, now: now), project: "").count, 2)
        let stats = FactoryStats(book.tasks, now: now)
        equal(stats.completed, 2)
        equal(stats.previous, 1)
        equal(stats.change, 1)
        equal(stats.reworkRate, 0.5)
        equal(stats.averageSeconds, 2400)
        equal(stats.needsYou, 0)
    }
}
