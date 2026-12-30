import Foundation
import Instrument

package struct RouterOverview: Sendable {
    package var scope: RouterScope
    package var counts: [String: Int]
    package var latest: [String: Date]

    package init(scope: RouterScope = .init(), counts: [String: Int] = [:], latest: [String: Date] = [:]) {
        self.scope = scope
        self.counts = counts
        self.latest = latest
    }

    package static func load(profile: URL) async throws -> Self {
        let catalog = try RouterCatalog(profile: profile)
        let contents = try RouterMap(profile: profile).read(catalog.scope)
        var result = Self(scope: catalog.scope)
        for hit in catalog.hits where !hit.candidate.isNew {
            let row = hit.candidate
            guard let record = contents.records[row.key], record.path == row.folderPath, record.summary != nil else { continue }
            let id = row.client.rawValue + ":" + row.folderPath
            result.counts[id, default: 0] += 1
            let date = Date(timeIntervalSince1970: Double(record.updatedMS) / 1000)
            result.latest[id] = max(result.latest[id] ?? .distantPast, date)
        }
        return result
    }
}
