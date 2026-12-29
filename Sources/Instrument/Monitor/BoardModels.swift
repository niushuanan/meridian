import Foundation

package enum BoardPinKind: String, Codable, Sendable, CaseIterable {
    case frontend, backend
    package var label: String { self == .frontend ? "前端 UI" : "后端 Bug" }
}

package enum BoardPinStatus: String, Codable, Sendable, CaseIterable {
    case unread, active, done, declined
    package var label: String {
        switch self {
        case .unread: "待审阅"
        case .active: "流向交付"
        case .done: "已上线"
        case .declined: "已不同意"
        }
    }
}

package struct BoardMetric: Codable, Equatable, Sendable, Identifiable {
    package var id: String { value + "|" + label }
    package let value, label: String
    package init(_ value: String, _ label: String) {
        self.value = value
        self.label = label
    }
    package init?(argument: String) {
        let parts = argument.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        value = parts[0]; label = parts[1]
    }
    package var record: [String: Any] { ["value": value, "label": label] }
}

package struct BoardPin: Codable, Equatable, Sendable, Identifiable {
    package let id: String
    package var day, environment: String
    package var kind: BoardPinKind
    package var title, summary: String
    package var metrics: [BoardMetric]
    package var evidence, origin, proposal, modules, rawSample: String
    package var media: [WorkMedia]
    package var status: BoardPinStatus
    package var declinedReason, userNote: String
    package var linkedTaskID, conversationID: String
    package var posX, posY: Double
    package var createdAt, updatedAt: Date

    package init(id: String, day: String, environment: String, kind: BoardPinKind, title: String,
                 summary: String = "", metrics: [BoardMetric] = [], evidence: String = "",
                 origin: String = "", proposal: String = "", modules: String = "", rawSample: String = "",
                 media: [WorkMedia] = [], status: BoardPinStatus = .unread,
                 declinedReason: String = "", userNote: String = "",
                 linkedTaskID: String = "", conversationID: String = "",
                 posX: Double = 0.52, posY: Double = 0.44,
                 createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id; self.day = day; self.environment = environment; self.kind = kind
        self.title = title; self.summary = summary; self.metrics = metrics
        self.evidence = evidence; self.origin = origin; self.proposal = proposal; self.modules = modules; self.rawSample = rawSample
        self.media = media; self.status = status; self.declinedReason = declinedReason
        self.userNote = userNote; self.linkedTaskID = linkedTaskID; self.conversationID = conversationID
        self.posX = posX; self.posY = posY; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        day = try c.decode(String.self, forKey: .day)
        environment = try c.decode(String.self, forKey: .environment)
        kind = try c.decode(BoardPinKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        metrics = try c.decodeIfPresent([BoardMetric].self, forKey: .metrics) ?? []
        evidence = try c.decodeIfPresent(String.self, forKey: .evidence) ?? ""
        origin = try c.decodeIfPresent(String.self, forKey: .origin) ?? ""
        proposal = try c.decodeIfPresent(String.self, forKey: .proposal) ?? ""
        modules = try c.decodeIfPresent(String.self, forKey: .modules) ?? ""
        rawSample = try c.decodeIfPresent(String.self, forKey: .rawSample) ?? ""
        media = try c.decodeIfPresent([WorkMedia].self, forKey: .media) ?? []
        status = try c.decodeIfPresent(BoardPinStatus.self, forKey: .status) ?? .unread
        declinedReason = try c.decodeIfPresent(String.self, forKey: .declinedReason) ?? ""
        userNote = try c.decodeIfPresent(String.self, forKey: .userNote) ?? ""
        linkedTaskID = try c.decodeIfPresent(String.self, forKey: .linkedTaskID) ?? ""
        conversationID = try c.decodeIfPresent(String.self, forKey: .conversationID) ?? ""
        posX = try c.decodeIfPresent(Double.self, forKey: .posX) ?? 0.52
        posY = try c.decodeIfPresent(Double.self, forKey: .posY) ?? 0.44
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    package var record: [String: Any] {
        ["id": id, "day": day, "environment": environment, "kind": kind.rawValue, "kindLabel": kind.label,
         "title": title, "summary": summary, "metrics": metrics.map(\.record), "evidence": evidence,
         "origin": origin, "proposal": proposal, "modules": modules, "rawSample": rawSample,
         "media": media.map { ["path": $0.path, "caption": $0.caption, "kind": $0.kind.rawValue] },
         "status": status.rawValue, "statusLabel": status.label, "declinedReason": declinedReason,
         "userNote": userNote, "linkedTaskID": linkedTaskID, "conversationID": conversationID,
         "posX": posX, "posY": posY, "createdAt": createdAt.formatted(.iso8601),
         "updatedAt": updatedAt.formatted(.iso8601)]
    }
}

package struct BoardRun: Codable, Equatable, Sendable, Identifiable {
    package let id: String
    package var day: String
    package var environments, windows: [String]
    package var status, conversationID, note: String
    package var pinCount: Int
    package var startedAt: Date
    package var finishedAt: Date?

    package init(id: String, day: String, environments: [String], windows: [String],
                 status: String = "running", conversationID: String = "", note: String = "",
                 pinCount: Int = 0, startedAt: Date = Date(), finishedAt: Date? = nil) {
        self.id = id; self.day = day; self.environments = environments; self.windows = windows
        self.status = status; self.conversationID = conversationID; self.note = note
        self.pinCount = pinCount; self.startedAt = startedAt; self.finishedAt = finishedAt
    }

    package var record: [String: Any] {
        var row: [String: Any] = ["id": id, "day": day, "environments": environments, "windows": windows,
                                  "status": status, "conversationID": conversationID, "note": note,
                                  "pinCount": pinCount, "startedAt": startedAt.formatted(.iso8601)]
        if let finishedAt { row["finishedAt"] = finishedAt.formatted(.iso8601) }
        return row
    }
}

package struct BoardPinInput: Sendable {
    package var id: String?
    package var day, environment: String?
    package var kind: BoardPinKind = .frontend
    package var title = ""
    package var summary = ""
    package var metrics = [BoardMetric]()
    package var evidence = ""
    package var origin = ""
    package var proposal = ""
    package var modules = ""
    package var rawSample = ""
    package var media = [WorkMedia]()
    package var posX, posY: Double?
    package init() {}
}

package enum BoardClock {
    package static let zone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    package static func dayKey(_ date: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    package static func date(from day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    package static func daysBetween(_ older: String, and newer: String) -> Int {
        guard let a = date(from: older), let b = date(from: newer) else { return 0 }
        return max(0, Int((b.timeIntervalSince(a) / 86400).rounded()))
    }

    package static func shortLabel(_ day: String, today: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        let base = "\(parts[1])月\(parts[2])日"
        return day == today ? base + " 今天" : base
    }
}
