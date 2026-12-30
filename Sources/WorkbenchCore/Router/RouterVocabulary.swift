import Foundation
import Instrument

struct RouterVocabulary {
    private let file: URL

    init(profile: URL) {
        file = RouterScope.directory(profile).appending(path: "vocabulary.json")
    }

    func read() throws -> [String] {
        guard file.exists else { return [] }
        return try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
    }

    // Learn short replacements only. Never persist the original transcription, sentences or appended instructions.
    func learn(from spoken: String, edited: String) throws {
        guard !spoken.isEmpty, spoken != edited else { return }
        let original = RouterTerms.words(spoken)
        let corrected = RouterTerms.words(edited)
        let start = zip(original, corrected).prefix(while: ==).count
        let end = zip(original.dropFirst(start).reversed(), corrected.dropFirst(start).reversed()).prefix(while: ==).count
        guard original.count > start + end, corrected.count > start + end else { return }
        let tokens = corrected[start..<(corrected.count - end)]
        guard tokens.count <= 4 else { return }
        let fragment = tokens.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: #"[-_. ]*"#)
        guard let range = edited.range(of: fragment, options: .regularExpression) else { return }
        let term = String(edited[range])
        guard (2...40).contains(term.count), term.contains(where: \.isLetter),
              Evidence.redact(edited).contains(term), !term.contains("〔已隐藏〕") else { return }
        var entries = try read()
        entries.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
        entries.insert(term, at: 0)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try PrivateFile.replace(file, with: JSONEncoder().encode(Array(entries.prefix(128))))
    }
}

package struct RouterFeedback: Sendable {
    let plan: RoutePlan?
    let spoken: String

    package init(plan: RoutePlan?, spoken: String) {
        self.plan = plan
        self.spoken = spoken
    }

    func record(profile: URL, target: RouterCandidate, prompt: String) {
        if let plan {
            do { try RouterMap(profile: profile).record(plan, delivered: target, prompt: prompt) }
            catch { NSLog("无法保存对话改选统计。") }
        }
        do { try RouterVocabulary(profile: profile).learn(from: spoken, edited: prompt) }
        catch { NSLog("无法保存本次术语纠正。") }
    }
}
