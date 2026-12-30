import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testRouterMap() async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let profile = sample.profile
        let folder = sample.folder.path
        let catalog = try RouterCatalog(profile: profile)
        var scope = catalog.scope
        equal(scope.folders.count, 2)
        equal(scope.enabledCount, 1)
        for i in scope.folders.indices {
            scope.folders[i].alias = scope.folders[i].client == .codex ? "供应链" : "扫码平台"
            scope.folders[i].enabled = scope.folders[i].client == .codex
        }
        try scope.save(profile: profile)
        let probe = ContextProbe(profile: profile)
        equal(try probe.scope(), scope)
        let nested = sample.folder.appending(path: "Subproject", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("子项目独有线索".utf8).write(to: nested.appending(path: "Hidden.swift"))
        try Data("父项目独有线索".utf8).write(to: sample.folder.appending(path: "Root.swift"))
        try sample.database(".codex/state_5.sqlite", """
            INSERT INTO projects(id,name) VALUES('nested','嵌套目录');
            INSERT INTO project_roots VALUES('nested',0,'\(nested.path)');
            """)
        let discovered = try RouterCatalog(profile: profile).scope
        equal(discovered.folders.first { $0.path == nested.path }?.enabled, false)
        equal(try probe.probeWorkspace(query: "父项目独有线索").count, 1)
        equal(try probe.probeWorkspace(query: "子项目独有线索").isEmpty, true)
        equal(try probe.probeWorkspace(query: "子项目独有线索", folder: folder).isEmpty, true)
        equal(try probe.probeWorkspace(query: "子项目独有线索", folder: nested.path).isEmpty, true)
        equal(try probe.search(query: "Scanner").isEmpty, true)
        do {
            _ = try probe.messages(client: "antigravity", conversationId: sample.ag)
            throw Problem("未启用的对话仍可被读取。")
        } catch let error as Problem { equal(error.localizedDescription, "找不到这条桌面对话。") }
        let hidden = await ContextSnapshot.capture(profile: profile)
        equal(hidden.candidates.map(\.client), [.codex, .codex])
        equal(hidden.index.prefix.contains(sample.ag), false)
        equal(await hidden.resolve(client: .antigravity, conversationId: sample.ag), nil)
        equal(hidden.candidates.first?.alias, "供应链")
        let other = profile.appending(path: "Another")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let additional = RouterCandidate(client: .codex, folderPath: other.path)
        equal(RouterScope.discover([additional], profile: profile, saved: scope).folders.last?.enabled, false)
        let excluded = ["outside-of-project", "sidecar", ".worktrees/feature", "demo-wt/fix"]
        for path in excluded {
            let url = profile.appending(path: path)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let entry = RouterCandidate(client: .codex, folderPath: url.path)
            equal(RouterScope.discover([entry], profile: profile, saved: nil).folders.isEmpty, true)
        }
        let original = try ConversationSummary.updating(nil, with: """
            {"origin_anchor":"改进库存盘点","milestones":["接入扫描枪"],"current_focus":"修复重连",
             "keywords":["QuickRouter","货架核查","store-mono"]}
            """)
        let update = try ConversationSummary.updating(original, with: """
            {"origin_anchor":"无关新主题","milestones":["接入扫描枪","已交付重连","\(String(repeating: "联调验证", count: 30))"],
             "current_focus":"\(String(repeating: "通过扫码复测", count: 20))","keywords":["QuickRouter","StockLedger"]}
            """)
        equal(update.originAnchor, original.originAnchor)
        equal(update.milestones.first, original.milestones.first)
        equal(update.keywords, original.keywords + ["StockLedger"])
        equal(try ConversationSummary.updating(update, with: #"{"operation":"NOOP"}"#), update)
        try require(update.rendered.count <= 200 && update.rendered.contains("改进库存盘点")
                    && update.rendered.contains("QuickRouter") && update.rendered.contains("扫码复测"), "摘要超过预算或主线丢失")
        let target = RouterCandidate(client: .codex, folderPath: folder, conversationId: sample.codex,
                                     updatedAt: .now, title: "继续", alias: "供应链")
        let map = RouterMap(profile: profile)
        let record = SummaryRecord(target, alias: target.alias, summary: original, cursor: SummaryCursor(ordinal: 5))
        try map.save(record, replacing: nil)
        let contents = try map.read(scope)
        equal(contents.records[target.key], record)
        equal(RouterTerms.substrings("库存盘点", words: ["库存", "盘点"]), ["库存盘点"])
        for query in ["盘点", "存盘点", "quick", "router", "mono", "ickRou", "供应链"] {
            equal(try map.search(query, candidates: [target], limit: 3).rooms.first?.key, target.key)
        }
        let next = SummaryRecord(target, alias: target.alias, summary: update, cursor: SummaryCursor(ordinal: 7))
        try map.save(next, replacing: record)
        let saved = try map.read(scope)
        equal(saved.version > contents.version, true)
        equal(try map.search("重连", candidates: [target], limit: 3).rooms.first, target)
        equal(try map.search("StockLedger", candidates: [target], limit: 3).rooms, [target])
        let rendered = await ContextSnapshot.capture(profile: profile)
        equal(rendered.candidates.first?.summaryText, update.headline)
        equal(try map.read(RouterScope()).records.isEmpty, true)
        try sample.database(".codex/state_5.sqlite", """
            WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<30)
            INSERT INTO threads(id,title,updated_at_ms) SELECT 'early-'||i,'历史主题 '||i,i FROM seq;
            """)
        let complete = await ContextSnapshot.capture(profile: profile)
        equal(complete.candidates.filter { !$0.isNew }.count, 31)
        equal(complete.candidates.contains { $0.conversationId == "early-1" }, true)
        print("PASS Router map · independent scope, scoped queries, anchored summaries, bilingual word and substring indexes")
    }
}
