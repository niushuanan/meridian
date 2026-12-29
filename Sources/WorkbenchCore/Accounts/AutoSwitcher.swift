import Foundation
import Instrument

package struct SwitchFailure: Error, Sendable {
    package let code, message, hint: String
    package let exit: Int32
    init(_ code: String, _ message: String, _ hint: String, exit: Int32 = 4) {
        self.code = code; self.message = message; self.hint = hint; self.exit = exit
    }
}

package struct AutoSwitcher: Sendable {
    private let store: AccountStore

    package init(_ store: AccountStore) {
        self.store = store
    }

    package func checkLimit(threadID: String) throws -> LimitCheck {
        let accounts = store.discover(), settings = try store.settings()
        var check = try LimitDetector(home: store.codexHome).check(threadID)
        guard let card = accounts.current, card.current else { return check }
        check.effectiveThreshold = settings.effectiveThreshold(for: card.id)
        if let quota = store.cached(card.id) {
            check.quotaUpdatedAt = quota.updated
            let now = Date()
            let lowest = Self.readings(quota, now: now).min()
            if check.canCheckThreshold {
                check.remaining = lowest
                // A low reading holds until reset. Earlier high readings exclude this turn's final usage.
                let stale = now.timeIntervalSince(quota.updated) > 900 || quota.updated < (check.completedAt ?? .distantPast)
                if stale && !check.thresholdReached { check.remaining = nil }
            } else {
                check.remaining = lowest
            }
        }
        return check
    }

    package static func readings(_ quota: Quota, now: Date) -> [Double] {
        quota.windows.filter {
            [18000, 604800].contains($0.seconds) && ($0.reset ?? .distantFuture) > now
        }.map(\.remaining)
    }
}
