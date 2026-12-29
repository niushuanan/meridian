import Foundation
import Instrument

// The menu bar needs a fresh total, even with the panel closed. Only the panel needs each batch.
@MainActor final class MenuFeed {
    private let source: TokenSource
    private let root: URL
    private let publish: (Result<LedgerPulse, Error>) -> Void
    private var raw = LedgerPulse()
    var sequence: UInt64 { raw.sequence }
    private var lastRead = Date.distantPast
    private var delayed: Task<Void, Never>?
    private var reading = false

    init(root: URL, source: TokenSource = TokenSource(clientTotalsOnly: true),
         publish: @escaping (Result<LedgerPulse, Error>) -> Void) {
        self.root = root
        self.source = source
        self.publish = publish
    }

    func accept(_ pulse: LedgerPulse, panelOpen: Bool) {
        let immediate = panelOpen || raw.day != pulse.day || raw.isReady != pulse.isReady
        if !immediate, raw.today == pulse.today, raw.cached == pulse.cached, raw.hours == pulse.hours { return }
        raw = pulse
        let delay = lastRead.timeIntervalSinceNow + 5
        if immediate || delay <= 0 {
            renew()
        } else if delayed == nil && !reading {
            delayed = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.renew()
            }
        }
    }

    func renew() {
        delayed?.cancel()
        delayed = nil
        guard !reading, !raw.day.isEmpty else { return }
        let now = Date()
        let day = LocalDay.string(Int(now.timeIntervalSince1970 + 28800) / 86400)
        if raw.day < day && raw.isReady {
            raw = LedgerPulse()
            raw.isReady = true
            raw.day = day
        }
        let pulse = raw
        lastRead = now
        reading = true
        Task {
            let result: Result<LedgerPulse, Error>
            do { result = .success(try await merge(pulse, now: now)) }
            catch { result = .failure(error) }
            reading = false
            // Warm index and completed catch-up can have the same sequence.
            if raw.day == pulse.day && raw.sequence == pulse.sequence && raw.isReady == pulse.isReady {
                publish(result)
            } else { renew() }
        }
    }

    nonisolated private func merge(_ pulse: LedgerPulse, now: Date) async throws -> LedgerPulse {
        let day = Int(now.timeIntervalSince1970 + 28800) / 86400
        let snapshot = try await source.snapshot(root: root, after: LocalDay.string(day - 1), now: now)
        return pulse.projected(snapshot)
    }
}
