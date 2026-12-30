import Foundation
import Instrument
import MenuPanel

// The menu bar needs a fresh total, even with the panel closed. Only the panel needs each batch.
@MainActor final class MenuFeed {
    private let source: TokenSource
    private let root: URL
    private let publish: (Result<LedgerPulse, Error>) -> Void
    var sources = [String]() {
        didSet { if sources != oldValue { renew(force: true) } }
    }
    private var raw = LedgerPulse()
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

    func renew(force: Bool = false) {
        delayed?.cancel()
        delayed = nil
        guard !raw.day.isEmpty else { return }
        let now = Date()
        let day = LocalDay.string(Int(now.timeIntervalSince1970 + 28800) / 86400)
        if raw.day < day && raw.isReady {
            raw = LedgerPulse()
            raw.isReady = true
            raw.day = day
        }
        let pulse = raw
        lastRead = now
        guard sources.contains("dsh") else { publish(.success(pulse)); return }
        guard !reading else { return }
        reading = true
        Task { [sources] in
            let result: Result<LedgerPulse, Error>
            do { result = .success(try await merge(pulse, now: now, force: force)) }
            catch { result = .failure(error) }
            reading = false
            guard self.sources == sources else { renew(force: true); return }
            // Warm index and completed catch-up can have the same sequence.
            if raw.day == pulse.day && raw.sequence == pulse.sequence && raw.isReady == pulse.isReady {
                publish(result)
            } else { renew() }
        }
    }

    nonisolated private func merge(_ pulse: LedgerPulse, now: Date, force: Bool) async throws -> LedgerPulse {
        let day = Int(now.timeIntervalSince1970 + 28800) / 86400
        let snapshot = try await source.snapshot(root: root, after: LocalDay.string(day - 1), now: now, force: force)
        return pulse.projected(snapshot)
    }
}

// The open panel's existing clock coalesces usage changes. Never retry an unchanged total on each tick.
struct MenuSummary {
    var received: LedgerPulse.Totals?
    private var requested: LedgerPulse.Totals?
    private var nextRead = Date.distantPast

    mutating func reset(_ data: inout PanelContent) {
        self = MenuSummary()
        data.remaining = []
        data.cost = nil
    }

    mutating func needsRead(_ pulse: LedgerPulse, opening: Bool = false, force: Bool = false, now: Date = Date()) -> Bool {
        let totals = pulse.totals
        if !force {
            guard pulse.isReady, totals != received else { return false }
            if !opening && (totals == requested || now < nextRead) { return false }
        }
        requested = totals
        nextRead = now.addingTimeInterval(5)
        return true
    }
}

// One reader per open panel. A newer check-in supersedes both rows and errors in flight.
@MainActor final class MenuTasks {
    private let ledger: FactoryLedger
    private let publish: (Result<[WorkEvent], Error>) -> Void
    private var observer: NSObjectProtocol?
    private var reader: Task<Void, Never>?
    private var revision = 0

    init(root: URL, publish: @escaping (Result<[WorkEvent], Error>) -> Void) {
        ledger = FactoryLedger(root: root)
        self.publish = publish
        observer = ledger.observe { [weak self] in self?.reload() }
    }

    func reload() {
        guard observer != nil else { return }
        revision += 1
        guard reader == nil else { return }
        reader = Task {
            while !Task.isCancelled {
                let current = revision
                let result = await Task.detached(priority: .utility) { [ledger] in try ledger.active() }.result
                guard !Task.isCancelled else { return }
                if current != revision { continue }
                reader = nil
                publish(result)
                return
            }
        }
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        reader?.cancel()
    }
}
