import Foundation
import Instrument

// Use the same day boundary as the token ledger, including for authors in other time zones.
enum ActivityClock {
    static func day(_ date: Date) -> Int { (Int(date.timeIntervalSince1970) + 28800) / 86400 }
}

package struct CommitDay: Codable, Sendable {
    package static let kinds = ["feat", "fix", "refactor", "test", "docs", "chore", "其他"]
    package let day: Int
    package let merge: Bool
    package var hours = [Int](repeating: 0, count: 24)
    package var types = [Int](repeating: 0, count: kinds.count)
    package var subject = ""
    package var count: Int { hours.reduce(0, +) }

    package init(day: Int, merge: Bool) {
        self.day = day
        self.merge = merge
    }

    mutating func add(_ title: String, hour: Int) {
        if subject.isEmpty { subject = Evidence.redact(String(title.prefix(120))) }
        let prefix = title.prefix { $0.isLetter }.lowercased()
        let kind = Self.kinds.firstIndex(of: prefix) ?? Self.kinds.count - 1
        types[kind] += 1
        hours[hour] += 1
    }
}

struct GitActivity {
    let profile: URL
    let location: String
    let common, directory: URL

    init(entry: WorkspaceEntry, profile: URL) throws {
        self.profile = profile
        let path = ConfigDetect.expand(entry.path, profile: profile)
        location = path
        let data = try EfficiencyProcess("git", profile: profile, seconds: 8).output(
            ["-C", path, "rev-parse", "--path-format=absolute", "--git-common-dir", "--git-dir"])
        let paths = String(decoding: data, as: UTF8.self).split(separator: "\n")
        guard paths.count == 2 else { throw Problem("工作区不是 Git 仓库。") }
        common = URL(fileURLWithPath: String(paths[0])).resolvingSymlinksInPath().standardizedFileURL
        directory = URL(fileURLWithPath: String(paths[1])).resolvingSymlinksInPath().standardizedFileURL
    }

    func remote(for entry: WorkspaceEntry) throws -> RepositoryRemote {
        let data = try EfficiencyProcess("git", profile: profile, seconds: 8)
            .output(["-C", location, "remote", "get-url", "origin"], allowMissing: true)
        return RepositoryRemote(String(decoding: data, as: UTF8.self), entry: entry)
    }

    // Refs are often updated in place. Checking the directory alone misses a push or a commit.
    func stamps() -> [FileStamp?] {
        var files = [common.appending(path: "HEAD"), common.appending(path: "packed-refs"),
                     common.appending(path: "shallow")]
        if common != directory { files.append(directory.appending(path: "HEAD")) }
        let refs = common.appending(path: "refs")
        if let paths = FileManager.default.enumerator(atPath: refs.path) {
            let names = paths.compactMap { $0 as? String }.sorted()
            files.append(contentsOf: names.map { refs.appending(path: $0) })
        }
        return files.map(FileStamp.init)
    }

    func authors(aliases: [String]) throws -> [String] {
        let data = try EfficiencyProcess("git", profile: profile, seconds: 8)
            .output(["-C", location, "config", "--null", "--get-regexp", #"^user\.(name|email)$"#], allowMissing: true)
        let configured = String(decoding: data, as: UTF8.self).split(separator: "\0").compactMap {
            $0.split(separator: "\n", maxSplits: 1).dropFirst().first.map(String.init)
        }
        let items = (configured + aliases).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !items.isEmpty else { throw Problem("请在工作区设置中补充 Git 用户名或邮箱。") }
        return items.sorted()
    }

    func history(authors: [String]) throws -> [CommitDay] {
        // Separate traversals let Git classify merges without reading any parent identifiers.
        let git = EfficiencyProcess("git", profile: profile, seconds: 8)
        var days = [CommitDay](), seen = [String: Bool]()
        for merge in [false, true] {
            var buffer = Data(), row = [String](), positions = [Int: Int]()
            let args = ["-C", location, "log", "--all", merge ? "--merges" : "--no-merges",
                        "--no-show-signature", "--no-notes", "-z", "--format=%aI%x00%at%x00%an%x00%ae%x00%s"]
            let status = try git.stream(args) { chunk in
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 0) {
                    row.append(String(decoding: buffer[..<end], as: UTF8.self))
                    buffer.removeSubrange(...end)
                    guard row.count == 5 else { continue }
                    defer { row.removeAll(keepingCapacity: true) }
                    guard authors.contains(row[2].lowercased()) || authors.contains(row[3].lowercased()),
                          let seconds = Int(row[1]), seconds >= 0 else { continue }
                    let key = row[0] + "\0" + row[4]
                    guard seen.updateValue(true, forKey: key) == nil else { continue }
                    let time = seconds + 28800, day = time / 86400
                    if positions[day] == nil {
                        positions[day] = days.count
                        days.append(CommitDay(day: day, merge: merge))
                    }
                    days[positions[day]!].add(row[4], hour: time / 3600 % 24)
                }
            }
            guard status == 0, buffer.isEmpty, row.isEmpty else { throw Problem("读取提交记录失败，请检查 Git 仓库。") }
        }
        return days.sorted { $0.day < $1.day }
    }
}
