import Foundation
import Instrument

// Deliberately separate from the Codable monitor settings and their export.
package struct MonitorConnection: Equatable, Sendable {
    package enum Auth: Equatable, Sendable {
        case sshKey(String), password(String)
    }

    package var hosts = [String]()
    package var user = ""
    package private(set) var port: Int?
    package var auth = Auth.sshKey("")
    package var jumpHost = ""
    package private(set) var legacyHostCount = 0

    package init() {}

    package var addresses: String {
        get { hosts.joined(separator: ", ") }
        set {
            hosts = newValue.split { $0.isWhitespace || $0 == "," || $0 == "，" }.map(String.init)
            legacyHostCount = 0
        }
    }

    package mutating func setPort(_ text: String) throws {
        if text.isEmpty { port = nil; return }
        guard text.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(text), (1...65535).contains(value) else {
            throw Problem("SSH 端口请填写 1 到 65535 之间的整数。")
        }
        port = value
    }

    fileprivate init(_ row: [String: Any]) {
        if let values = row["hosts"] as? [String] {
            hosts = values
        } else if let records = row["hosts"] as? [[String: Any]] {
            legacyHostCount = records.count
            hosts = records.map { $0.text("host").isEmpty ? $0.text("address") : $0.text("host") }.filter { !$0.isEmpty }
        }
        user = row.text("user")
        port = row.number("port")
        jumpHost = row.text("jumpHost")
        let key = ["sshKey", "identityFile", "keyPath"].map { row.text($0) }.first { !$0.isEmpty } ?? ""
        let password = row.text("password")
        auth = key.isEmpty && !password.isEmpty ? .password(password) : .sshKey(key)
    }

    fileprivate func applyChanges(from old: Self, to row: inout [String: Any]) {
        if hosts != old.hosts { row["hosts"] = hosts }
        if user != old.user { row["user"] = user.isEmpty ? nil : user }
        if port != old.port { row["port"] = port }
        if jumpHost != old.jumpHost { row["jumpHost"] = jumpHost.isEmpty ? nil : jumpHost }
        if auth != old.auth {
            for field in ["sshKey", "identityFile", "keyPath", "password"] { row[field] = nil }
            switch auth {
            case .sshKey(let path): if !path.isEmpty { row["sshKey"] = path }
            case .password(let password): if !password.isEmpty { row["password"] = password }
            }
        }
    }
}

// The collector owns its connection data. Keep the original dictionaries local to this file.
struct MonitorFiles {
    private typealias Row = [String: Any]
    let profile: URL
    var file: URL { DesktopBridge(profile: profile).directory.appending(path: "targets.json") }

    private func document() throws -> Row {
        guard (FileStamp(file)?.size ?? 0) > 0 else { return [:] }
        guard let row = object(try Data(contentsOf: file)), row["targets"] == nil || row["targets"] is [Row] else {
            throw Problem("监控目标格式有误，已保留原文件。")
        }
        return row
    }

    private func target(_ row: Row, _ index: Int) -> MonitorTarget {
        let id = row.text("id").isEmpty ? "target-\(index + 1)" : row.text("id")
        let name = row.text("name")
        return .init(id: id, name: name.isEmpty ? id : name, source: id, enabled: row["enabled"] as? Bool ?? true)
    }

    func read() throws -> MonitorConfig? {
        let row = try document()
        guard !row.isEmpty else { return nil }
        var monitor = MonitorConfig()
        monitor.defaultWorkspace = row.text("workspace")
        monitor.enabled = row["enabled"] as? Bool ?? true
        monitor.targets = (row["targets"] as? [Row] ?? []).enumerated().map { target($0.element, $0.offset) }
        return monitor
    }

    private func index(of item: MonitorTarget, in rows: [Row]) -> Int? {
        func find(_ id: String) -> Int? { rows.indices.first { target(rows[$0], $0).id == id } }
        return find(item.id) ?? (item.source.isEmpty ? nil : find(item.source))
    }

    func connections(for items: [MonitorTarget]) throws -> [String: MonitorConnection] {
        let rows = try document()["targets"] as? [Row] ?? []
        var result = [String: MonitorConnection]()
        for item in items {
            if let i = index(of: item, in: rows) { result[item.id] = MonitorConnection(rows[i]) }
        }
        return result
    }

    func updateConnection(for id: String, in monitor: MonitorConfig,
                          _ edit: (inout MonitorConnection) throws -> Void) throws -> MonitorConnection {
        guard let item = monitor.targets.first(where: { $0.id == id }) else { throw Problem("该环境已移除。") }
        var row = try document()
        var rows = row["targets"] as? [Row] ?? []
        let i = index(of: item, in: rows) ?? rows.count
        if i == rows.count { rows.append([:]) }
        let old = MonitorConnection(rows[i])
        var next = old
        try edit(&next)
        rows[i].merge(targetRow(item, in: monitor)) { _, current in current }
        next.applyChanges(from: old, to: &rows[i])
        row["targets"] = rows
        try write(encode(row), to: file)
        return MonitorConnection(rows[i])
    }

    private func targetRow(_ item: MonitorTarget, in config: MonitorConfig) -> Row {
        ["id": item.id, "name": item.name, "enabled": config.enabled && item.enabled]
    }

    private func encode(_ row: Row) throws -> Data {
        try JSONSerialization.data(withJSONObject: row, options: [.prettyPrinted, .withoutEscapingSlashes])
    }

    private func write(_ bytes: Data, to path: URL) throws {
        if !path.exists {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        try PrivateFile.replace(path, with: bytes)
    }

    private func patched(_ config: MonitorConfig, previous: MonitorConfig) throws -> Data {
        var row = try document()
        if config.defaultWorkspace != previous.defaultWorkspace { row["workspace"] = config.defaultWorkspace }
        let toggled = config.enabled != previous.enabled
        if toggled { row["enabled"] = config.enabled }
        if toggled || config.targets != previous.targets {
            var targets = row["targets"] as? [Row] ?? []
            var matched = [String: Bool]()
            for i in targets.indices {
                let current = target(targets[i], i)
                let old = previous.targets.first { $0.id == current.id || $0.source == current.id }
                guard let value = config.targets.first(where: { $0.id == current.id || $0.source == current.id }) else {
                    // Keep external rows intact. A removed target keeps its connection data but stops collecting.
                    if old != nil { targets[i]["enabled"] = false }
                    continue
                }
                matched[value.id] = true
                if value.id != current.id { targets[i]["id"] = value.id }
                if old?.name != value.name { targets[i]["name"] = value.name }
                if toggled || old?.enabled != value.enabled { targets[i]["enabled"] = config.enabled && value.enabled }
            }
            for item in config.targets where matched[item.id] == nil {
                targets.append(targetRow(item, in: config))
            }
            row["targets"] = targets
        }
        return try encode(row)
    }

    func commit(from old: MonitorConfig, to new: MonitorConfig, syncSchedule: Bool, _ save: () throws -> Void) throws {
        var changes = [(URL, Data)]()
        if old.targets != new.targets || old.defaultWorkspace != new.defaultWorkspace || old.enabled != new.enabled {
            changes.append((file, try patched(new, previous: old)))
        }
        let schedule = BoardSchedule(profile: profile)
        let paused = schedule.pausedFile
        var moved: (from: URL, to: URL)?
        var written = [(URL, Data?)]()
        do {
            if syncSchedule || old.schedule != new.schedule {
                // Only sidecar.json runs. Keep the external job and its private arguments intact while paused.
                if new.schedule == nil, schedule.file.exists { moved = (schedule.file, paused) }
                if new.schedule != nil, !schedule.file.exists, paused.exists { moved = (paused, schedule.file) }
                if let move = moved { try FileManager.default.moveItem(at: move.from, to: move.to) }
                if let time = new.schedule, schedule.file.exists {
                    changes.append((schedule.file, try schedule.updatedData(time)))
                }
            }
            for (path, bytes) in changes {
                let prior = path.exists ? try Data(contentsOf: path) : nil
                try write(bytes, to: path)
                written.append((path, prior))
            }
            try save()
        } catch {
            for (path, prior) in written.reversed() {
                if let prior { try PrivateFile.replace(path, with: prior) }
                else { try FileManager.default.removeItem(at: path) }
            }
            if let moved, !moved.from.exists { try FileManager.default.moveItem(at: moved.to, to: moved.from) }
            throw error
        }
    }
}
