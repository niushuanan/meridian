import Foundation

package struct BoardScheduleSlot: Sendable, Equatable, Identifiable {
    package let id, name: String
    package let hour, minute: Int
    package let timeZone: String
    package init(id: String, name: String, hour: Int, minute: Int, timeZone: String) {
        self.id = id
        self.name = name
        self.hour = hour
        self.minute = minute
        self.timeZone = timeZone
    }

    package var time: String { String(format: "%02d:%02d", hour, minute) }
}

package struct BoardScheduleState: Sendable, Equatable {
    package let hour, minute: Int
    package let timeZone: String
    package let slots: [BoardScheduleSlot]
    package var time: String { String(format: "%02d:%02d", hour, minute) }
    package static let duration = 150

    package init(hour: Int, minute: Int, timeZone: String, slots: [BoardScheduleSlot]) {
        self.hour = hour
        self.minute = minute
        self.timeZone = timeZone
        self.slots = slots
    }

    package func preview(hour: Int, minute: Int) -> Self {
        Self(hour: hour, minute: minute, timeZone: timeZone, slots: slots)
    }

    // Interpret each job in its configured zone, including windows across midnight.
    package func distance(to slot: BoardScheduleSlot) -> Int {
        let zone = TimeZone(identifier: timeZone) ?? .current
        let other = TimeZone(identifier: slot.timeZone) ?? .current
        let offset = (zone.secondsFromGMT() - other.secondsFromGMT()) / 60
        return ((slot.hour - hour) * 60 + slot.minute - minute + offset + 2880) % 1440
    }

    package var end: String {
        let total = (hour * 60 + minute + Self.duration) % 1440
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func overlaps(_ slot: BoardScheduleSlot) -> Bool {
        let delta = distance(to: slot)
        return delta >= 1440 - 30 || delta < Self.duration
    }

    package var conflicts: [BoardScheduleSlot] { slots.filter(overlaps) }

    package var suggestion: Self? {
        let start = hour * 60 + minute
        for offset in stride(from: 5 - minute % 5, through: 1440, by: 5) {
            let time = (start + offset) % 1440
            let plan = preview(hour: time / 60, minute: time % 60)
            if !slots.contains(where: plan.overlaps) { return plan }
        }
        return nil
    }
    package var conflictHint: String {
        let names = conflicts.map { "\($0.name)（\($0.time)）" }
        return names.isEmpty ? "" : "与以下任务时间重叠　" + names.joined(separator: "、")
    }

    package var record: [String: Any] {
        let daily: [[String: Any]] = slots.map {
            ["id": $0.id, "name": $0.name, "time": $0.time, "hour": $0.hour, "minute": $0.minute,
             "timeZone": $0.timeZone, "conflicts": overlaps($0)]
        }
        return ["hour": hour, "minute": minute, "time": time, "timeZone": timeZone,
                "slots": daily, "conflictHint": conflictHint]
    }
}

package struct BoardSchedule: Sendable {
    private static let board = "daily-monitor-board"
    private let directory: URL
    package let profile: URL
    package var file: URL { directory.appending(path: Self.board + "/sidecar.json") }

    package var pausedFile: URL { file.appendingPathExtension("paused") }

    package init(profile: URL) {
        directory = profile.appending(path: ".gemini/config/sidecars")
        self.profile = profile
    }

    private struct Daily {
        let hour, minute: Int
        let zone: TimeZone
        let prefix: String

        init?(_ raw: String) {
            var fields = raw.split(whereSeparator: \.isWhitespace)[...]
            if let first = fields.first, first.hasPrefix("CRON_TZ=") {
                guard let named = TimeZone(identifier: String(first.dropFirst("CRON_TZ=".count))) else { return nil }
                zone = named
                prefix = String(first) + " "
                fields = fields.dropFirst()
            } else {
                zone = .current
                prefix = ""
            }
            guard fields.count == 5, let m = Int(fields.removeFirst()), let h = Int(fields.removeFirst()),
                  (0..<60).contains(m), (0..<24).contains(h), fields.allSatisfy({ $0 == "*" }) else { return nil }
            hour = h
            minute = m
        }
    }

    private struct Schedule {
        var object: [String: Any]
        var args: [Any]
        let daily: Daily

        init(_ file: URL) throws {
            guard file.exists else { throw Problem("找不到看板定时配置，请先启用 daily-monitor-board。") }
            let data: Data
            do { data = try Data(contentsOf: file) }
            catch { throw Problem("无法读取看板定时配置，请检查文件权限。") }
            guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  row["builtin"] as? String == "schedule", let args = row["args"] as? [Any],
                  let cron = args.first as? String, let daily = Daily(cron) else {
                throw Problem("看板定时配置无效，请检查每天的执行时刻和时区。")
            }
            self.object = row
            self.args = args
            self.daily = daily
        }

        // Only migrate the old board template. Custom names, command arguments and instructions stay intact.
        mutating func setTime(hour: Int, minute: Int, timeZone: String? = nil) {
            let prefix = timeZone.map { "CRON_TZ=" + $0 + " " } ?? daily.prefix
            args[0] = prefix + "\(minute) \(hour) * * *"
            if let name = object["display_name"] as? String {
                object["display_name"] = name.replacing(/^每日 \d{2}:\d{2} 监控[画看]板深度巡检$/, with: "每日监控看板深度巡检")
            }
            if let description = object["description"] as? String {
                object["description"] = description.replacing(/^每天 \d{2}:\d{2}（[^）]+）启动 2–3 小时的只读巡检。/,
                    with: "按当前排班启动，预留 2–3 小时进行只读巡检。")
            }
            if let prompt = args.last as? String, prompt.starts(with: /^执行 \d{2}:\d{2} 监控[画看]板深度巡检。/) {
                args[args.count - 1] = prompt
                    .replacing(/^执行 \d{2}:\d{2} 监控[画看]板深度巡检。/, with: "按当前排班启动监控看板深度巡检。")
                    .replacing(/允许用 2–3 小时查透高价值问题，\d{2}:\d{2} 前收尾，避开 \d{2}:\d{2} 磁盘清理。/,
                        with: "留足 2–3 小时深度研判。先用 meridian board schedule --json 核对排班，在下一项定时任务开始前收尾。")
                    .replacing(/核对 \d{2}:\d{2} 主干同步结果/, with: "核对最近一次主干同步结果")
            }
            object["args"] = args
        }
    }

    package func read(paused: Bool = false) throws -> BoardScheduleState {
        let board = try Schedule(paused ? pausedFile : file).daily
        let directories = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                      options: .skipsHiddenFiles)
        var slots = [BoardScheduleSlot]()
        for child in directories where child.lastPathComponent != Self.board {
            guard let other = try? Schedule(child.appending(path: "sidecar.json")) else { continue }
            let id = child.lastPathComponent
            let name = other.object["display_name"] as? String ?? ""
            let time = other.daily
            slots.append(BoardScheduleSlot(id: id, name: name.isEmpty ? id : name, hour: time.hour, minute: time.minute,
                                           timeZone: time.zone.identifier))
        }
        slots.sort { ($0.hour, $0.minute, $0.id) < ($1.hour, $1.minute, $1.id) }
        return BoardScheduleState(hour: board.hour, minute: board.minute, timeZone: board.zone.identifier, slots: slots)
    }

    package func updatedData(_ time: MonitorScheduleConfig) throws -> Data {
        var current = try Schedule(file)
        current.setTime(hour: time.hour, minute: time.minute, timeZone: time.timeZone == current.daily.zone.identifier ? nil : time.timeZone)
        return try JSONSerialization.data(withJSONObject: current.object, options: [.prettyPrinted, .withoutEscapingSlashes])
    }
}
