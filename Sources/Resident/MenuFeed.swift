import Foundation
import Instrument

actor MenuFeed {
    private let source: TokenSource

    init(source: TokenSource = TokenSource(clientTotalsOnly: true)) { self.source = source }

    func merge(_ raw: LedgerPulse, root: URL, now: Date = Date()) async throws -> LedgerPulse {
        let day = Int(now.timeIntervalSince1970 + 28800) / 86400
        let snapshot = try await source.snapshot(root: root, after: LocalDay.string(day - 1), now: now)
        return raw.projected(snapshot)
    }

    func alerts(root: URL) throws -> [WorkEvent] {
        try FactoryLedger(root: root).active()
    }
}
