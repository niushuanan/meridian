import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    private var rate:Rate {
        Rate(model:"gpt-6.3-astra",input:8,cacheRead:0.4,cacheWrite:10,output:40,source:"OpenAI",status:"matched")
    }
    func testPricing() {
        let u = Usage(1_000_000,100_000,2_000_000,20_000,50_000)
        let amount = Amount(u,1,0,rate)
        equal(amount.cost,13); equal(amount.savings,15.2)
        equal(Amount(u,1,42,nil).cost,42)
        equal(Amount(u,1,42,rate).cost,42)
        equal(Amount(u,1,0,nil).missing,u.processed)
    }
    private func sample() throws -> LedgerAnalytics {
        var bytes = Bytes(), detail = Bytes()
        bytes.put("2026-12-15")
        let start = try LedgerAnalytics.number("2026-12-01")
        for day in 0..<15 {
            let n:UInt64 = day == 7 ? 4_000_000:1_000_000
            var d = DayTotal(date:LocalDay.string(start+day),client:"codex",locked:true)
            let u = Usage(n/4,n/4,n/2,0,n/8)
            d.add(u,hour:10); d.encode(&bytes)
            detail.put(UInt32(1)); detail.put(rate.model); detail.put("openai")
            u.store(&detail); detail.put(UInt64(1)); detail.put(UInt64(0))
            let stat = Hourly.Stat(tokens:n,calls:1,cacheTokens:n/2,outputTokens:n/4,cost:nil)
            stat.store(&detail); detail.put(UInt32(24))
            for i in 0..<24 {
                if i == 10 { stat.store(&detail) }
                else { Hourly.Stat(tokens:0,calls:nil,cacheTokens:nil,outputTokens:nil,cost:nil).store(&detail) }
            }
        }
        bytes.put(UInt32(detail.data.count)); bytes.data.append(detail.data); bytes.put(UInt32(0))
        let h = try History(bytes.frame(1,UInt64(start*86400000),15))
        var a = try LedgerAnalytics(h,pricing:Pricing(rows:[rate]))
        let now = Date(timeIntervalSince1970:Double((start+15)*86400))
        var b = Bytes()
        let f = Fact(thread:"T",id:"R",model:rate.model,turn:"",ms:UInt64(now.timeIntervalSince1970*1000),usage:Usage(999))
        f.encode(&b); b.put(UInt8(0))
        f.encode(&b); b.put(UInt8(1)); Usage(10,2,1).store(&b)
        Cursor().encode(&b)
        let log = b.frame(2,1,2)
        try a.append(log,now:now); try a.append(log,now:now)
        return a
    }
    func testLedgerDetail() throws {
        let a = try sample()
        var filter = AuditFilter()
        filter.query = "Astra6.3"
        let report = AuditReport(a,filter)
        equal(report.total.tokens,18_000_013); equal(report.total.calls,16)
        equal(report.total.usage.reasoning,2_250_000)
        equal(report.models.count,1); equal(report.hourly[8].sum.tokens,13)
        filter.query = "6.2"; equal(AuditReport(a,filter).total.tokens,0)
        filter.query = "OPENAI"; filter.grain = 1
        equal(AuditReport(a,filter).periods.reduce(UInt64(0)) { $0+$1.sum.tokens },report.total.tokens)
    }
    func testHourlyGroups() {
        func slots(_ first: UInt64, _ second: UInt64) -> [Amount] {
            [Amount(Usage(first), 1, 0, nil), Amount(Usage(second), 1, 0, nil)]
        }
        let book = LedgerAnalytics(at: Date(timeIntervalSince1970: 1_800_000_000), days: 1,
            clients: ["codex", "claude"], samples: [
                (0, "codex", "first", slots(0, 1)),
                (0, "claude", "second", slots(2, 3)),
                (0, "claude", "third", slots(4, 5))
            ])
        let report = AuditReport(book, AuditFilter())
        equal(report.hourly[0].clients.map { $0.sum.tokens }, [6])
        equal(report.hourly[1].clients.map { $0.sum.tokens }, [1, 8])
    }
    func testForecastAndRanks() throws {
        let report = try AuditReport(sample(),AuditFilter())
        equal(report.ranking(0).first?.label,"2026-12-08")
        equal(report.milestones.last?.value,10_000_000)
        equal(report.fastestStage,nil)
        equal(report.next,100_000_000)
        equal(report.remaining.prefix(8).reduce(0,+),0)
        precondition(report.remaining[10] > 0)
        let path = report.growth(0)
        equal(path.count,31)
        var history = report.journey
        let last = history.count - 1
        let fit = GrowthForecast.fit(history.dropLast(), through: history[last].day, metric: 0)!
        history[last].sum.usage.input += 3_000_000
        let updated = fit.project(today: history[last].sum.value(0))
        let rebuilt = GrowthForecast.build(history, metric: 0)
        equal(updated.map(\.value), rebuilt.map(\.value))
        equal(updated.map(\.low), rebuilt.map(\.low))
        equal(updated.map(\.high), rebuilt.map(\.high))
        precondition(path.allSatisfy { $0.low <= $0.value && $0.value <= $0.high })
    }
    func testMilestones() throws {
        var book = try sample()
        func report(_ amounts:[UInt64]) -> AuditReport {
            equal(amounts.count,book.rows.count)
            for (i,n) in amounts.enumerated() { book.rows[i].sum.usage = Usage(n) }
            return AuditReport(book,AuditFilter())
        }
        let stages = report([1,9,10,10,10,10,25,25,10,10,10,10,10,10,1,1].map { UInt64($0)*1_000_000_000 })
        equal(stages.milestones.filter { $0.value >= 10_000_000_000 }.map(\.value), (1...16).map { UInt64($0)*10_000_000_000 })
        equal(stages.fastestStage.map { stages.milestones[$0].value },70_000_000_000)
    }
    func testGenerationModels() throws {
        func parse(_ name:String?) throws -> Generation {
            // 1.4 contains model 1535 and 7 input tokens. 1.19 is its optional name.
            var body:[UInt8] = [34,5,8,255,11,16,7]
            if let name { body += [154,1,UInt8(name.utf8.count)] + name.utf8 }
            let blob = [10,UInt8(body.count)] + body
            return try blob.withUnsafeBytes { try Generation.parse($0)! }
        }
        // Field 3 already includes both thinking (9) and response (10).
        let usage: [UInt8] = [16, 20, 24, 13, 72, 8, 80, 5]
        let copy = [18, UInt8(usage.count)] + usage
        let message = [34, UInt8(usage.count)] + usage + [138, 1, UInt8(copy.count)] + copy
        let row = [10, UInt8(message.count)] + message
        let generation = try row.withUnsafeBytes { try Generation.parse($0) }
        equal(generation?.tokens, Usage(20, 13, 0, 0, 8))
        equal(generation?.visible, 5)
        equal(generation?.mirrored, true)
        equal(generation?.tokens.processed, 33)
        let neon = "gemini-4-neon", named = try parse(neon), old = try parse(nil)
        equal(named.modelName,neon); equal(named.model,1535)
        equal(old.modelName,"1535"); equal(try parse("").modelName,"1535")
        var base = Bytes(), b = Bytes()
        base.put("2026-12-15"); base.put(UInt32(0)); base.put(UInt32(0))
        let price = Rate(model:neon,input:1,cacheRead:nil,cacheWrite:nil,output:2,source:"test",status:nil)
        var book = try LedgerAnalytics(History(base.frame(1,1,0)),pricing:Pricing(rows:[price]))
        let names = [old.modelName,"1532",named.modelName,"1530","9999","1535"]
        for (i,name) in names.enumerated() {
            let id = i == names.count-1 ? "codex":"ag/\(i)"
            Fact(thread:"T",id:id,model:name,turn:"",ms:1_800_000_000_000,usage:named.tokens).encode(&b)
            b.put(UInt8(1)); named.tokens.store(&b)
        }
        Cursor().encode(&b)
        try book.append(b.frame(2,1,names.count),now:Date(timeIntervalSince1970:1_800_000_000))
        let all = AuditReport(book,AuditFilter())
        equal(all.total.tokens,42); equal(all.total.calls,6)
        equal(book.models.map(\.modelID), names)
        equal(all.models.map { book.models[$0.id].name }.sorted(),
              [neon, "gemini-4-hydrogen-tiered-high", "9999", "1535"].sorted())
        equal(all.models.first?.sum.tokens,21); equal(all.models.first?.sum.calls,3)
        equal(all.total.missing,21)
    }
}
