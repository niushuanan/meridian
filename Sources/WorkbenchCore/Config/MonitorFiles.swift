import Foundation
import Instrument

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
                targets.append(["id": item.id, "name": item.name, "enabled": config.enabled && item.enabled])
            }
            row["targets"] = targets
        }
        return try JSONSerialization.data(withJSONObject: row, options: [.prettyPrinted, .withoutEscapingSlashes])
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
                if prior == nil {
                    try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                }
                try PrivateFile.replace(path, with: bytes)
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
