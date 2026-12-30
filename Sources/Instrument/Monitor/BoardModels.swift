import Foundation

package enum BoardPinKind: String, Codable, Sendable, CaseIterable {
    case error, perf, ux

    // The ledger and CLI accept the former wire names. Only new names are written.
    package init?(rawValue: String) {
        switch rawValue {
        case "error", "backend": self = .error
        case "perf": self = .perf
        case "ux", "frontend": self = .ux
        default: return nil
        }
    }

    package var label: String {
        switch self {
        case .error: "服务报错"
        case .perf: "性能与资源"
        case .ux: "体验优化"
        }
    }
}

package enum BoardSeverity: String, Codable, Sendable, CaseIterable {
    case p0, p1, p2
    package var label: String {
        switch self {
        case .p0: "线上高危"
        case .p1: "代码隐患"
        case .p2: "体验优化"
        }
    }
}

package struct BoardCollabMode: RawRepresentable, Codable, Equatable, Sendable {
    package let rawValue: String
    package static let agCodex = Self(rawValue: "ag-codex")
    package static let agSolo = Self(rawValue: "ag-solo")

    package init(rawValue: String) {
        self.rawValue = rawValue == "agCodex" ? "ag-codex" : rawValue == "agSolo" ? "ag-solo" : rawValue
    }

    package static func preferred(_ config: WorkbenchConfig) -> Self {
        let id = config.monitor.defaultLoopID
        return Self(rawValue: !id.isEmpty ? id : config.collaboration.mode == .loop ? config.collaboration.defaultLoopID : "")
    }

    package static var allCases: [Self] {
        let loops = WorkbenchConfig.current.collaboration.loops
        return loops.isEmpty ? [Self(rawValue: "")] : loops.map { Self(rawValue: $0.id) }
    }

    package var label: String {
        WorkbenchConfig.current.collaboration.loops.first { $0.id == rawValue }?.name ?? (rawValue.isEmpty ? "自由协作" : rawValue)
    }
}

package struct BoardRoutePlan: Codable, Equatable, Sendable {
    package var workspace, projectID, conversationID, conversationTitle: String
    package var agentID: String?
    package var collab: BoardCollabMode
    package var isNewConversation: Bool { conversationID.isEmpty }

    package init(workspace: String = "", projectID: String = "", conversationID: String = "",
                 conversationTitle: String = "", collab: BoardCollabMode = .preferred(.current), agentID: String? = nil) {
        self.workspace = workspace
        self.projectID = projectID
        self.conversationID = conversationID
        self.conversationTitle = conversationTitle
        self.collab = collab
        self.agentID = agentID
    }

    package var record: [String: Any] {
        ["agentID": agentID ?? "", "workspace": workspace, "projectID": projectID, "conversationID": conversationID,
         "conversationTitle": conversationTitle, "collab": collab.rawValue, "isNewConversation": isNewConversation]
    }
}

package enum BoardPinStatus: String, Codable, Sendable, CaseIterable {
    case unread, active, verifying, done, declined
    package var label: String {
        switch self {
        case .unread: "待审阅"
        case .active: "处理中"
        case .verifying: "待复检"
        case .done: "已验真解决"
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
    package var awaitingReceipt: Bool { status == .unread && !linkedTaskID.isEmpty && !conversationID.isEmpty }
    package var severity: BoardSeverity
    package var issueKey, firstDay: String
    package var verifiedDay = ""
    package var seenCount: Int
    package var steps: [String]
    package var dossierPath, prodAction: String
    package var route: BoardRoutePlan
    package var verificationNote: String
    package var resolvedSteps: [String] {
        if !steps.isEmpty { return steps }
        return proposal.split(separator: "→").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    package func reviewStatus(_ workState: WorkState?) -> BoardPinStatus {
        status == .active && !linkedTaskID.isEmpty && workState == .done ? .verifying : status
    }

    mutating func reopen(day: String, note: String) {
        self.day = day
        status = .unread
        verifiedDay = ""
        verificationNote = note.isEmpty ? "复检发现问题复发，已重新打开。" : note
        linkedTaskID = ""
        conversationID = ""
    }

    // Preserve coordinates in the existing CLI and stored records.
    package var posX, posY: Double
    package var createdAt, updatedAt: Date

    package init(id: String, day: String, environment: String, kind: BoardPinKind, title: String,
                 summary: String = "", metrics: [BoardMetric] = [], evidence: String = "",
                 origin: String = "", proposal: String = "", modules: String = "", rawSample: String = "",
                 media: [WorkMedia] = [], status: BoardPinStatus = .unread,
                 declinedReason: String = "", userNote: String = "",
                 linkedTaskID: String = "", conversationID: String = "",
                 posX: Double = 0, posY: Double = 0,
                 createdAt: Date = Date(), updatedAt: Date = Date(),
                 severity: BoardSeverity = .p1, issueKey: String = "", firstDay: String = "", seenCount: Int = 1,
                 steps: [String] = [], dossierPath: String = "", prodAction: String = "",
                 route: BoardRoutePlan = .init(), verificationNote: String = "", verifiedDay: String = "") {
        self.id = id; self.day = day; self.environment = environment; self.kind = kind
        self.title = title; self.summary = summary; self.metrics = metrics
        self.evidence = evidence; self.origin = origin; self.proposal = proposal; self.modules = modules; self.rawSample = rawSample
        self.media = media; self.status = status; self.declinedReason = declinedReason
        self.userNote = userNote; self.linkedTaskID = linkedTaskID; self.conversationID = conversationID
        self.posX = posX; self.posY = posY; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.severity = severity; self.issueKey = issueKey; self.firstDay = firstDay.isEmpty ? day : firstDay
        self.verifiedDay = verifiedDay
        self.seenCount = seenCount; self.steps = steps; self.dossierPath = dossierPath
        self.prodAction = prodAction; self.route = route; self.verificationNote = verificationNote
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
        posX = try c.decodeIfPresent(Double.self, forKey: .posX) ?? 0
        posY = try c.decodeIfPresent(Double.self, forKey: .posY) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        severity = try c.decodeIfPresent(BoardSeverity.self, forKey: .severity) ?? .p1
        issueKey = try c.decodeIfPresent(String.self, forKey: .issueKey) ?? ""
        firstDay = try c.decodeIfPresent(String.self, forKey: .firstDay) ?? day
        verifiedDay = try c.decodeIfPresent(String.self, forKey: .verifiedDay) ?? ""
        seenCount = try c.decodeIfPresent(Int.self, forKey: .seenCount) ?? 1
        steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
        dossierPath = try c.decodeIfPresent(String.self, forKey: .dossierPath) ?? ""
        prodAction = try c.decodeIfPresent(String.self, forKey: .prodAction) ?? ""
        route = try c.decodeIfPresent(BoardRoutePlan.self, forKey: .route) ?? .init()
        verificationNote = try c.decodeIfPresent(String.self, forKey: .verificationNote) ?? ""
    }

    package var record: [String: Any] {
        ["id": id, "day": day, "environment": environment, "kind": kind.rawValue, "kindLabel": kind.label,
         "title": title, "summary": summary, "metrics": metrics.map(\.record), "evidence": evidence,
         "origin": origin, "proposal": proposal, "modules": modules, "rawSample": rawSample,
         "media": media.map { ["path": $0.path, "caption": $0.caption, "kind": $0.kind.rawValue] },
         "status": status.rawValue, "statusLabel": status.label, "declinedReason": declinedReason,
         "userNote": userNote, "linkedTaskID": linkedTaskID, "conversationID": conversationID,
         "severity": severity.rawValue, "severityLabel": severity.label, "issueKey": issueKey,
         "firstDay": firstDay, "verifiedDay": verifiedDay, "seenCount": seenCount, "steps": steps, "resolvedSteps": resolvedSteps,
         "dossierPath": dossierPath, "prodAction": prodAction, "route": route.record, "verificationNote": verificationNote,
         "posX": posX, "posY": posY, "createdAt": createdAt.formatted(.iso8601),
         "updatedAt": updatedAt.formatted(.iso8601)]
    }
}

package struct BoardRun: Codable, Equatable, Sendable, Identifiable {
    package static let yesterday = "昨天全天（00:00–24:00）"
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
    package var kind: BoardPinKind = .ux
    package var title = ""
    package var summary = ""
    package var metrics = [BoardMetric]()
    package var evidence = ""
    package var origin = ""
    package var proposal = ""
    package var modules = ""
    package var rawSample = ""
    package var media = [WorkMedia]()
    package var severity: BoardSeverity = .p1
    package var issueKey = ""
    package var firstDay = ""
    package var seenCount = 1
    package var steps = [String]()
    package var dossierSourcePath = ""
    package var prodAction = ""
    package var route = BoardRoutePlan()
    package var verificationNote = ""
    package var posX, posY: Double?
    package init() {}
}

package enum BoardClock {
    package static var zone: TimeZone { WorkbenchConfig.current.monitor.zone }

    package static func dayKey(_ date: Date = Date(), zone: TimeZone = zone) -> String {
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

    package static func shifted(_ day: String, by days: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        guard let base = date(from: day), let moved = cal.date(byAdding: .day, value: days, to: base) else { return day }
        return dayKey(moved)
    }

    package static func shortLabel(_ day: String, today: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        let base = "\(parts[1])月\(parts[2])日"
        return day == today ? base + " 今天" : base
    }

    package static func compactLabel(_ day: String, today: String) -> String {
        if day == today { return "今天" }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        return "\(parts[1])/\(parts[2])"
    }
}
