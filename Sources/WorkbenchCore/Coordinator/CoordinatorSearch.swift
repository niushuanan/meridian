import Foundation
import Instrument

extension CoordinatorLedger {
    static func cjkBigrams(_ text: String) -> String {
        var out = [String](), run = [Character]()
        func flush() {
            guard !run.isEmpty else { return }
            if run.count == 1 { out.append(String(run[0])) }
            else { for i in 0..<(run.count - 1) { out.append(String([run[i], run[i + 1]])) } }
            run.removeAll(keepingCapacity: true)
        }
        for ch in text {
            if let first = ch.unicodeScalars.first, isCJK(first), !ch.isPunctuation { run.append(ch) } else { flush() }
        }
        flush()
        return out.joined(separator: " ")
    }

    private static func asciiRuns(_ text: String) -> [String] {
        let trim = CharacterSet(charactersIn: ",.;!?()[]{}\"'`<>:：，。！？、")
        var out = [String](), buf = [Unicode.Scalar]()
        func flush() {
            guard !buf.isEmpty else { return }
            let token = String(String.UnicodeScalarView(buf)).trimmingCharacters(in: trim).lowercased()
            if !token.isEmpty { out.append(token) }
            buf.removeAll(keepingCapacity: true)
        }
        for s in text.unicodeScalars {
            if isCJK(s) || CharacterSet.whitespacesAndNewlines.contains(s) { flush() } else { buf.append(s) }
        }
        flush()
        return out
    }

    static func insertSearchRow(_ db: CoordinatorDB, message: CoordinatorMessage, project: String, taskID: String) throws {
        var chunks = [stripStateEnvelope(message.text)]
        if let card = message.card { chunks.append(contentsOf: [card.title, card.summary]) }
        for a in message.attachments { chunks.append(contentsOf: [a.name, a.caption]) }
        let combined = chunks.filter { !$0.isEmpty }.joined(separator: " ")
        guard !combined.isEmpty else { return }
        try db.run("""
            INSERT INTO coordinator_search_fts (rowid, message_id, segment_id, role, project, task_id, created_at, words, cjk_bigrams)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.int(message.seq), .text(message.id), .text(message.segmentID), .text(message.role.rawValue),
                  .text(project), .text(taskID), .int(message.createdAtMs), .text(combined), .text(cjkBigrams(combined))])
    }

    static func upsertSearchRow(_ db: CoordinatorDB, message: CoordinatorMessage, project: String, taskID: String) throws {
        try db.run("DELETE FROM coordinator_search_fts WHERE rowid = ?", [.int(message.seq)])
        try insertSearchRow(db, message: message, project: project, taskID: taskID)
    }

    private static func ftsExpr(for query: String) -> String? {
        var strong = [String](), single = [String](), seen = [String: Bool]()
        for part in query.components(separatedBy: CharacterSet.whitespacesAndNewlines) where !part.isEmpty {
            for bg in cjkBigrams(part).split(separator: " ").map(String.init) where seen.updateValue(true, forKey: bg) == nil {
                let q = "\"\(bg.replacingOccurrences(of: "\"", with: ""))\""
                if bg.count >= 2 { strong.append(q) } else { single.append(q) }
            }
            for word in asciiRuns(part) where seen.updateValue(true, forKey: word) == nil {
                strong.append("\"\(word.replacingOccurrences(of: "\"", with: ""))\"")
            }
        }
        let chosen = strong.isEmpty ? single : strong
        return chosen.isEmpty ? nil : chosen.joined(separator: " AND ")
    }

    private static func makeSnippet(words: String, fallback: String, query: String) -> String {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty, let range = words.range(of: needle, options: .caseInsensitive) {
            let start = words.index(range.lowerBound, offsetBy: -40, limitedBy: words.startIndex) ?? words.startIndex
            let end = words.index(range.upperBound, offsetBy: 60, limitedBy: words.endIndex) ?? words.endIndex
            return "\(start > words.startIndex ? "…" : "")\(words[start..<range.lowerBound])«\(words[range])»\(words[range.upperBound..<end])\(end < words.endIndex ? "…" : "")"
        }
        return fallback.isEmpty ? String(words.prefix(120)) : fallback
    }

    package func searchMessages(query: String, sinceMs: Int64? = nil, untilMs: Int64? = nil, project: String? = nil,
                                taskID: String? = nil, role: String? = nil, excludeMessageID: String? = nil,
                                excludeSegmentID: String? = nil, cursor: Int = 0, limit: Int = 8) throws -> CoordinatorSearchPage {
        guard let expr = Self.ftsExpr(for: query) else {
            return CoordinatorSearchPage(totalHits: 0, monthly: [], hits: [], nextCursor: nil)
        }
        var page = CoordinatorSearchPage(totalHits: 0, monthly: [], hits: [], nextCursor: nil)
        try withRead { db in
            var filters = ["coordinator_search_fts MATCH ?"], params: [SQLValue] = [.text(expr)]
            if let sinceMs { filters.append("created_at >= ?"); params.append(.int(sinceMs)) }
            if let untilMs { filters.append("created_at <= ?"); params.append(.int(untilMs)) }
            if let project, !project.isEmpty { filters.append("project = ?"); params.append(.text(project)) }
            if let taskID, !taskID.isEmpty { filters.append("task_id = ?"); params.append(.text(taskID)) }
            if let role, !role.isEmpty { filters.append("role = ?"); params.append(.text(role)) }
            if let excludeMessageID, !excludeMessageID.isEmpty { filters.append("message_id != ?"); params.append(.text(excludeMessageID)) }
            if let excludeSegmentID, !excludeSegmentID.isEmpty { filters.append("segment_id != ?"); params.append(.text(excludeSegmentID)) }
            let clause = filters.joined(separator: " AND ")
            let total = Int(try db.scalarInt("SELECT COUNT(*) FROM coordinator_search_fts WHERE \(clause)", params) ?? 0)
            var monthly = [CoordinatorMonthBucket](), hits = [CoordinatorSearchHit]()
            try db.each("SELECT strftime('%Y-%m', created_at / 1000, 'unixepoch', 'localtime') AS ym, COUNT(*) FROM coordinator_search_fts WHERE \(clause) GROUP BY ym ORDER BY ym DESC", params) {
                monthly.append(CoordinatorMonthBucket(month: $0.text(0), count: Int($0.int(1))))
            }
            let cap = min(max(1, limit), 50), off = max(0, cursor)
            try db.each("""
                SELECT message_id, segment_id, role, project, task_id, created_at, words,
                       snippet(coordinator_search_fts, 6, '«', '»', '…', 20), bm25(coordinator_search_fts)
                FROM coordinator_search_fts WHERE \(clause)
                ORDER BY bm25(coordinator_search_fts), created_at DESC LIMIT ? OFFSET ?
                """, params + [.int(Int64(cap)), .int(Int64(off))]) { r in
                hits.append(CoordinatorSearchHit(messageID: r.text(0), segmentID: r.text(1), role: r.text(2), project: r.text(3),
                                                 taskID: r.text(4), snippet: Self.makeSnippet(words: r.text(6), fallback: r.text(7), query: query),
                                                 createdAtMs: r.int(5), score: r.double(8)))
            }
            page = CoordinatorSearchPage(totalHits: total, monthly: monthly, hits: hits, nextCursor: off + hits.count < total ? off + hits.count : nil)
        }
        return page
    }

    package func readMessage(id: String, around: Int = 0, offset: Int = 0, maxChars: Int = 4000) throws -> CoordinatorReadResult? {
        let span = min(max(0, around), 3), start = max(0, offset), limit = max(1, maxChars)
        var out: CoordinatorReadResult?
        try withRead { db in
            guard let msg = try db.fetchMessage(id: id) else { return }
            let before = span == 0 ? [] : try db.messages("\(CoordinatorDB.messageSelect) WHERE seq < ? ORDER BY seq DESC LIMIT ?", [.int(msg.seq), .int(Int64(span))]).reversed()
            let after = span == 0 ? [] : try db.messages("\(CoordinatorDB.messageSelect) WHERE seq > ? ORDER BY seq ASC LIMIT ?", [.int(msg.seq), .int(Int64(span))])
            let chars = Array(msg.text), lo = min(start, chars.count), hi = min(lo + limit, chars.count)
            out = CoordinatorReadResult(message: msg, excerpt: String(chars[lo..<hi]), offset: lo, totalChars: chars.count,
                                        hasMore: hi < chars.count, before: before, after: after, attachmentPaths: msg.attachments.map(\.path))
        }
        return out
    }

    func precheckRecall(userText: String, activeSegmentID: String, excludeMessageID: String? = nil,
                        maxPointers: Int = 3, maxTokens: Int = 400) throws -> [CoordinatorRecallPointer] {
        let terms = Self.extractPrecheckTerms(userText)
        guard !terms.isEmpty else { return [] }
        let cues = ["之前", "上次", "还记得", "之前定过", "以前", "前面说", "earlier", "previously", "last time", "remember"]
        let hasCue = cues.contains { userText.localizedCaseInsensitiveContains($0) }
        var out = [CoordinatorRecallPointer]()
        try withRead { db in
            var rareCount = 0, veryRareCount = 0
            var hits = [String: (seg: String, ts: Int64, text: String, matched: [String])]()
            for term in terms {
                let expr = "\"\(term.replacingOccurrences(of: "\"", with: ""))\""
                var sql = "SELECT message_id, segment_id, created_at, words FROM coordinator_search_fts WHERE coordinator_search_fts MATCH ? AND segment_id != ?"
                var params: [SQLValue] = [.text(expr), .text(activeSegmentID)]
                if let excludeMessageID, !excludeMessageID.isEmpty { sql += " AND message_id != ?"; params.append(.text(excludeMessageID)) }
                var rows = [(String, String, Int64, String)]()
                try db.each(sql + " ORDER BY created_at DESC LIMIT 6", params) { rows.append(($0.text(0), $0.text(1), $0.int(2), $0.text(3))) }
                guard !rows.isEmpty && rows.count <= 5 else { continue }
                rareCount += 1
                if rows.count <= 2 { veryRareCount += 1 }
                for r in rows {
                    var cur = hits[r.0] ?? (r.1, r.2, r.3, [])
                    if !cur.matched.contains(term) { cur.matched.append(term) }
                    hits[r.0] = cur
                }
            }
            guard rareCount >= 2 || veryRareCount >= 1 || (rareCount >= 1 && hasCue) else { return }
            let ranked = hits.sorted { $0.value.matched.count != $1.value.matched.count ? $0.value.matched.count > $1.value.matched.count : $0.value.ts > $1.value.ts }
            var used = 0
            for (id, info) in ranked where out.count < maxPointers {
                let excerpt = String(info.text.prefix(120)), cost = Self.estimateTokens(excerpt) + 12
                if used + cost > maxTokens { break }
                used += cost
                out.append(CoordinatorRecallPointer(messageID: id, segmentID: info.seg, excerpt: excerpt, createdAtMs: info.ts, matchedTerms: info.matched))
            }
        }
        return out
    }

    private static func extractPrecheckTerms(_ text: String) -> [String] {
        let stopASCII: [String: Bool] = ["the": true, "and": true, "for": true, "with": true, "that": true,
                                         "this": true, "from": true, "have": true, "are": true, "was": true]
        let stopCJK: [String: Bool] = ["我们": true, "这个": true, "那个": true, "一下": true, "什么": true,
                                       "怎么": true, "可以": true, "已经": true, "现在": true, "之前": true, "上次": true]
        var terms = [String](), seen = [String: Bool]()
        func push(_ raw: String) {
            guard terms.count < 12, !raw.isEmpty, seen.updateValue(true, forKey: raw) == nil else { return }
            terms.append(raw)
        }
        let cleaned = stripStateEnvelope(text)
        for word in asciiRuns(cleaned) where word.count >= 3 && stopASCII[word] == nil { push(word) }
        for bg in cjkBigrams(cleaned).split(separator: " ").map(String.init) where bg.count >= 2 && stopCJK[bg] == nil { push(bg) }
        return terms
    }

    package func deliverables(from factory: FactoryLedger, kind: DeliverableKind? = nil, project: String? = nil,
                              cursor: String? = nil, limit: Int = 20) throws -> CoordinatorDeliverablePage {
        var latest = [String: CoordinatorDeliverable]()
        func include(_ item: CoordinatorDeliverable) {
            if let kind, item.kind != kind { return }
            if let project, !project.isEmpty, item.project != project { return }
            if let prev = latest[item.id], (prev.deliveredAtMs, prev.seq) >= (item.deliveredAtMs, item.seq) { return }
            latest[item.id] = item
        }
        for history in try factory.histories() {
            for ev in history {
                let ts = Self.nowMs(ev.date)
                for m in ev.media where !m.path.isEmpty {
                    include(CoordinatorDeliverable(taskID: ev.taskID, project: ev.project, title: ev.title, path: m.path,
                                                   caption: m.caption, kind: Self.classifyDeliverable(m.path), deliveredAtMs: ts, seq: ev.id))
                }
                if !ev.deliverable.isEmpty {
                    include(CoordinatorDeliverable(taskID: ev.taskID, project: ev.project, title: ev.title, path: ev.deliverable,
                                                   caption: ev.title, kind: Self.classifyDeliverable(ev.deliverable), deliveredAtMs: ts, seq: ev.id))
                }
            }
        }
        try withRead { db in
            for msg in try db.messages("\(CoordinatorDB.messageSelect) WHERE attachments_json != '[]' ORDER BY seq DESC LIMIT 200") {
                for a in msg.attachments {
                    include(CoordinatorDeliverable(taskID: msg.card?.taskID ?? "chat", project: msg.card?.project ?? "", title: a.name,
                                                   path: a.path, caption: a.caption.isEmpty ? a.name : a.caption,
                                                   kind: Self.classifyDeliverable(a.path), deliveredAtMs: msg.createdAtMs, seq: msg.seq))
                }
            }
        }
        var sorted = Array(latest.values).sorted {
            if $0.deliveredAtMs != $1.deliveredAtMs { return $0.deliveredAtMs > $1.deliveredAtMs }
            return $0.seq != $1.seq ? $0.seq > $1.seq : $0.id < $1.id
        }
        if let cursor, let key = Self.parseKeyset(cursor) {
            sorted = sorted.filter { $0.deliveredAtMs < key.0 || ($0.deliveredAtMs == key.0 && ($0.seq < key.1 || ($0.seq == key.1 && $0.id > key.2))) }
        }
        let cap = min(max(1, limit), 100), page = Array(sorted.prefix(cap))
        return CoordinatorDeliverablePage(items: page, nextCursor: sorted.count > cap ? page.last.map { "\($0.deliveredAtMs):\($0.seq):\($0.id)" } : nil)
    }

    private static func parseKeyset(_ cursor: String) -> (Int64, Int64, String)? {
        let parts = cursor.split(separator: ":", maxSplits: 2)
        guard parts.count == 3, let ts = Int64(parts[0]), let seq = Int64(parts[1]) else { return nil }
        return (ts, seq, String(parts[2]))
    }

    static func classifyDeliverable(_ path: String) -> DeliverableKind {
        let lower = path.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return .webpage }
        switch URL(fileURLWithPath: lower).pathExtension {
        case "html", "htm": return .webpage
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic": return .image
        case "csv", "tsv", "xls", "xlsx", "numbers": return .spreadsheet
        case "md", "txt", "pdf", "doc", "docx", "rtf", "ppt", "pptx", "key": return .document
        default: return .other
        }
    }
}
