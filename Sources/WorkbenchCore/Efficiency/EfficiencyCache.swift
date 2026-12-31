import Foundation
import Instrument

struct RepositoryCache: Codable, Sendable {
    let common: String
    var authors = [String]()
    var stamps = [FileStamp?]()
    var days = [CommitDay]()
    var ci = CIHistory()

    mutating func scan(_ git: GitActivity, aliases: [String]) throws -> Bool {
        let identities = try git.authors(aliases: aliases)
        let files = git.stamps()
        guard identities != authors || files != stamps else { return false }
        authors = identities
        days = identities.isEmpty ? [] : try git.history(authors: identities)
        stamps = files
        return true
    }
}

struct CIHistory: Codable, Sendable {
    var remote: RepositoryRemote?
    var service = ""
    var attempted, synced: Date?
    var runs = [CIRun]()
    var prior: [String: CIChange.FirstRound]?
    var issue = ""
    // Missing only in legacy caches which mixed all contributors and scheduled runs.
    var login: String? = ""
    var settled: [Int: Date]?
    var backfill: Bool?

    func needsSync(at date: Date, force: Bool) -> Bool {
        guard let remote, remote.adapter != .none else { return false }
        return force || backfill == true || date.timeIntervalSince(attempted ?? .distantPast) >= 900
    }

    func budget(force: Bool) -> Double {
        force || runs.isEmpty || backfill == true ? 45 : 15
    }

    mutating func record(_ page: CIPage, at now: Date) {
        attempted = now
        if !page.interrupted { synced = now }
        login = page.login
        runs = page.runs
        prior = page.prior.isEmpty ? nil : page.prior
        settled = page.settled.isEmpty ? nil : page.settled
        backfill = page.interrupted
        issue = page.notice
    }
}

struct EfficiencyCache: Sendable {
    let directory: URL
    var file: URL { directory.appending(path: "repositories.plist") }
    init(root: URL) { directory = root.appending(path: "Efficiency") }

    func read() throws -> [RepositoryCache] {
        guard file.exists else { return [] }
        let data = try PrivateFile.read(file)
        // This is a projection. Rebuild an older format from source, never the other way around.
        return (try? PropertyListDecoder().decode([RepositoryCache].self, from: data)) ?? []
    }

    func write(_ updates: [RepositoryCache], keeping active: [String]? = nil) throws {
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try PrivateFile.directory(directory)
        try PrivateFile.lock(directory.appending(path: "write.lock"), wait: true) {
            var rows = try read()
            if let active { rows.removeAll { !active.contains($0.common) } }
            for var row in updates {
                if let i = rows.firstIndex(where: { $0.common == row.common }) {
                    let fresh = rows[i].ci
                    if fresh.remote == row.ci.remote, fresh.service == row.ci.service,
                       fresh.login != nil, rows[i].authors == row.authors,
                       (fresh.attempted ?? .distantPast) > (row.ci.attempted ?? .distantPast) {
                        row.ci = fresh
                    }
                    rows[i] = row
                } else { rows.append(row) }
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try PrivateFile.replace(file, with: encoder.encode(rows))
        }
    }
}
