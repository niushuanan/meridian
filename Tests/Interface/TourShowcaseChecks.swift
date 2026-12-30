import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore
@testable import MenuPanel

extension OnboardingChecks {
    static func checkLedger(_ state: TokenState) throws {
        guard let book = state.book, let report = state.report, let daily = state.daily else {
            throw Problem("演示账本未载入")
        }
        let total = report.total
        try require(state.range == 3 && state.unit == .chinese && state.count(total.tokens) == "4,683.84亿" &&
                    total.tokens == 468_383_693_306 && total.calls == 3_495_386 &&
                    report.journey.count == 350 && report.clients.count == 6,
                    "导览账本的范围、单位或汇总有误 \(total.tokens) \(total.calls)")
        try require(Metric.cache.formatted(total, fx: nil) == "91.4%" && abs(total.cost - 476_858) < 0.01 &&
                    abs(total.savings - 1_758_842) < 0.01 && total.missing == 0,
                    "模型费用或缓存占比错误 \(total.cost) \(total.savings)")
        try require(daily.total.tokens == 1_036_000_000 && daily.total.tokens + daily.left == 2_790_000_000,
                    "今日用量或预计总量错误 \(daily.total.tokens) \(daily.left)")
        let names = ["gpt-6.3-astra", "gemini-4-neon", "claude-opus-4.8", "deepseek-v4-pro", "kimi-k3.1-pro",
                     "claude-sonnet-4.6", "gpt-6.2-sol", "gemini-4-hydrogen", "deepseek-v4-flash"]
        let marks = state.details.map { BrandLogos.modelMark($0.name, vendor: $0.vendor) }
        try require(state.details.map(\.name) == names &&
                    marks == [.openAI, .gemini, .claude, .deepSeek, .kimi, .claude, .openAI, .gemini, .deepSeek],
                    "九个示范模型的排序或标识错误 \(state.details.map(\.name))")
        for (range, expected) in [(1, "136.49亿"), (2, "604.62亿")] {
            var filter = AuditFilter()
            filter.range = range
            try require(state.count(AuditReport(book, filter).total.tokens) == expected, "短周期示范用量有误 \(range)")
        }
        print("PASS Tour data · 350 days, six clients, nine priced models, 468,383,693,306 tokens")
    }
}
