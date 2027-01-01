import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testSpeechGuard(_ router: QuickRouter, _ root: URL, _ clip: VoiceAudio) async throws {
        let scope = RouterScope(folders: [
            .init(.codex, path: "/StockScanner", alias: "小庄"),
            .init(.codex, path: "/inventory-app"),
            .init(.codex, path: "/HiddenProject", enabled: false)
        ])
        let vocabulary = RouterVocabulary(profile: root.appending(path: "vocabulary-profile"))
        try vocabulary.learn(from: "检查 QuickRoute", edited: "检查 QuickRouter")
        let snapshot = ContextSnapshot(candidates: [], profile: root, scope: scope, corrections: try vocabulary.read())
        func clean(_ text: String) -> String { SpeechGuard.clean(text, snapshot: snapshot) }
        equal(clean("嗯，给小 庄的stock scanner看看 quick router。"), "给小庄的StockScanner看看 QuickRouter。")
        equal(clean("um, 给code x查 quickrouterSDK 和 hiddenproject"), "给Codex查 quickrouterSDK 和 hiddenproject")
        equal(clean("uh, `um` hmm.ai src/hmm x-uh uh-uh --um let um = 2"),
              "`um` hmm.ai src/hmm x-uh uh-uh --um let um = 2")
        equal(clean("给inventory app改样式，保留 inventory_app 和 /tmp/inventory"), "给inventory-app改样式，保留 inventory_app 和 /tmp/inventory")
        let literals = #"print("um", 'uh', um) 和 let um: String，路径 "/tmp/my files/um""#
        equal(clean("uh, " + literals), literals)
        equal(SpeechGuard.preserves(#"打开 "/tmp/my files/scan""#, #"打开 "/tmp/my""#), false)
        equal(SpeechGuard.preserves(#"打开 /tmp/my\ files"#, "打开 /tmp/my"), false)
        let source = "不要 push，别删 ./Sources/Foo.swift 第 12 行，先用 --dry-run -p 88"
        for token in ["不要", "别", "./Sources/Foo.swift", "12", "--dry-run", "-p", "88"] {
            let unsafe = source.replacingOccurrences(of: token, with: "")
            equal(SpeechGuard.clean(source, snapshot: snapshot, polished: unsafe), source)
        }
        for word in ["禁止", "勿", "don't", "don’t", "not", "never", "NO", "can't", "nobody", "neither", "nor"] {
            equal(SpeechGuard.preserves(word + " push", "push"), false)
        }
        equal(SpeechGuard.preserves("不要发，不要删", "不要发，删"), false)
        for (spoken, changed) in [("未批准发布", "批准发布"), ("尚未合入", "已经合入"),
                                 ("只重启两台", "只重启一台"), ("把它排在第二", "把它排在第一"),
                                 ("先跑三次再跑十一次", "先跑十一次再跑三次")] {
            equal(SpeechGuard.clean(spoken, snapshot: snapshot, polished: changed), spoken)
        }
        equal(SpeechGuard.preserves("两台各两次", "两台"), false)
        equal(SpeechGuard.preserves("嗯，一起看一下第二组的两台", "看下第二组的两台。"), true)
        equal(SpeechGuard.preserves("别动 3.2", "别动 3.3"), false)
        equal(SpeechGuard.preserves("不要改 main.swift", "不要改它"), false)
        equal(SpeechGuard.clean("不要改", snapshot: snapshot, polished: "不要改。"), "不要改。")
        var chunks = [String]()
        equal(await router.polish(source, snapshot: snapshot, audio: clip) { chunks.append($0) }, source)
        equal(chunks, [])
        print("PASS Speech guard · scope, vocabulary, CJK, literals, negations, numbers, paths, flags and streaming")
    }
}
