import Foundation
import Instrument

enum RouteMemory {
    static func terms(_ prompt: String) -> [String] {
        let safe = Evidence.redact(prompt).lowercased()
        let stop = ["这个", "那个", "一下", "什么", "怎么", "我们", "这里", "现在", "帮忙", "帮我", "看看", "之前", "还是",
                    "继续", "改成", "修改", "修复", "问题", "功能", "页面", "项目", "方案", "对话", "打开", "处理", "不要",
                    "需要", "可以", "已经", "那边", "这边", "the", "and", "for", "this", "that", "please", "with"]
        var terms = [String]()
        func add(_ term: String) {
            guard (2...24).contains(term.count), term.contains(where: \.isLetter), !stop.contains(term),
                  !term.contains("隐藏"), !terms.contains(term), terms.count < 4 else { return }
            terms.append(term)
        }
        // The system tokenizer sometimes splits a short, unfamiliar name into individual characters.
        var fragment = ""
        func finishFragment() {
            if (2...4).contains(fragment.count), safe.contains(fragment) { add(fragment) }
            fragment = ""
        }
        for term in RouterTerms.words(safe) {
            if term.count == 1, let letter = term.first, !letter.isASCII, letter.isLetter,
               !"的了着过吗呢吧啊给在把请我你他它这那".contains(letter) {
                fragment += term
            } else {
                finishFragment()
                add(term)
            }
            if terms.count == 4 { break }
        }
        finishFragment()
        return terms
    }

    static func matches(_ query: String, words: [String], db: Database, projects: [ProjectProfile]) throws -> [[String: String]] {
        var hints = [[String: String]]()
        try db.query("SELECT term,path,hits FROM route_memory ORDER BY version DESC") { row in
            let term = row.text(0)
            guard hints.count < 4, words.contains(term) || (term.first?.isASCII == false && query.contains(term)),
                  let project = projects.first(where: { $0.source.path == row.text(1) }) else { return }
            hints.append(["term": term, "folder": project.source.displayPath, "times": String(row.number(2))])
        }
        return hints
    }

    static func learn(_ prompt: String, path: String, db: RouterMap.Writer) throws {
        let terms = terms(prompt)
        guard !terms.isEmpty else { return }
        try db.transaction {
            for term in terms {
                try db.execute("""
                    INSERT OR REPLACE INTO route_memory(term,path,hits)
                    VALUES(?1,?2,1+coalesce((SELECT hits FROM route_memory WHERE term=?1 AND path=?2),0))
                    """, [term, path])
            }
            try db.execute("""
                DELETE FROM route_memory WHERE version IN
                (SELECT version FROM route_memory ORDER BY version DESC LIMIT -1 OFFSET 128)
                """)
        }
    }
}
