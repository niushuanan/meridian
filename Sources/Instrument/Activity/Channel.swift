import Foundation

package enum Page: Int, Sendable, Codable, CaseIterable {
    case agent = 5, token = 0, accounts, board, pipeline, memory, settings = 6
    package static let primaryCases: [Page] = [.agent, .token, .accounts, .board, .pipeline, .memory]
    package var configID: String { ["token", "accounts", "board", "pipeline", "memory", "agent", "settings"][rawValue] }
    package static func fromConfigID(_ id: String) -> Page? {
        primaryCases.first { $0.configID == id }
    }
    package var shortcut: Int { (Self.primaryCases.firstIndex(of: self) ?? 0) + 1 }
    package var title: String { ["效能工程总览", "Codex 账号台", "监控看板", "交付流水线", "内存看板", "Commander", "系统设置"][rawValue] }
}

package struct QuickAccount: Codable, Sendable, Equatable, Identifiable {
    package var id, title, plan: String
    package var current: Bool
    package var windows: [Meter]
    package var stamp: Date?
    package struct Meter: Codable, Sendable, Equatable {
        package var title: String, left: Double
        package var reset: Date?
        package func remainingPercent(at now: Date) -> Double? {
            (reset ?? .distantFuture) > now ? left : nil
        }
        package func countdown(at now: Date) -> String {
            guard let reset else { return "重置时间未知" }
            let seconds = Int(ceil(reset.timeIntervalSince(now)))
            guard seconds > 0 else { return "待刷新" }
            let days = seconds / 86400
            let clock = String(format: "%02d:%02d:%02d", seconds / 3600 % 24, seconds / 60 % 60, seconds % 60)
            return (days > 0 ? "\(days) 天 " : "") + clock + " 后重置"
        }
        package init(_ title: String,_ left:Double, reset: Date? = nil) {
            self.title = title; self.left = left; self.reset = reset
        }
    }
    package func available(at now: Date) -> [Meter] {
        windows.filter { $0.remainingPercent(at: now) != nil }
    }
    package init(_ id:String, _ title:String, _ plan:String, _ current:Bool, _ windows:[Meter], stamp:Date? = nil) {
        self.id = id; self.title = title; self.plan = plan; self.current = current; self.windows = windows; self.stamp = stamp
    }
}

// No arbitrary strings for shell execution, credentials, file paths or user messages on this channel.
package struct Message: Sendable, Codable {
    package enum Action: String, Sendable, Codable {
        case routerSync, snapShot
        case voicePrepare, voiceToggle, voiceStart, voiceStop, voiceCancel, keyCapture, keyResume, keyEnabled, keyDisabled
        case open, assistant, account, check, cancel, refresh, batch, activity, status, ready, close, quit
    }
    package enum Status: String, Codable, Sendable {
        case queued, cancelled, changed, failed
    }
    package let action: Action
    package var page: Page?
    package var window: WindowTarget?
    package var id = ""
    package var status: Status?
    package var sequence: UInt64 = 0
    package var accounts: [QuickAccount]?
    package var forecast: [UInt64]?
    package var totals: LedgerPulse.Totals?
    package var cost: Double?
    package var unit: String?
    package static func destination(_ url: URL) -> Message? {
        guard url.scheme == "meridian", let name = url.host, var message = destination(name) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String { items.first { $0.name == key }?.value ?? "" }
        if name == "board", !value("id").isEmpty { message.id = "pin:" + value("id") }
        if name == "pipeline", !value("id").isEmpty { message.id = "work:" + value("id") }
        if name == "settings", !value("section").isEmpty { message.id = "section:" + value("section") }
        if name == "digest", !items.isEmpty {
            let period = ["day", "week", "month"].contains(value("period")) ? value("period") : "day"
            let offset = min(0, Int(value("offset")) ?? 0)
            let hours = Int(value("hours")) ?? 0
            message.id = "digest:\(period):\(offset):\(hours):" + value("project")
        }
        return message
    }

    package static func destination(_ name: String) -> Message? {
        switch name {
        case "agent": Message(.open, .agent)
        case "tour": Message(.open, id: "tour")
        case "token": Message(.open, .token)
        case "accounts": Message(.open, .accounts)
        case "board": Message(.open, .board)
        case "pipeline": Message(.open, .pipeline)
        case "digest": Message(.open, .pipeline, id: "digest")
        case "memory": Message(.open, .memory)
        case "settings": Message(.open, .settings)
        case "commands": Message(.assistant)
        default: nil
        }
    }

    package init(_ action:Action, _ page:Page? = nil, id:String = "", sequence:UInt64 = 0) {
        self.action = action; self.page = page; self.id = id; self.sequence = sequence
    }
}

// Serial, off-main delivery. Coalesce stale notifications while preserving every user action.
package final class Channel: @unchecked Sendable {
    private let output: FileHandle
    private let queue = DispatchQueue(label:"workbench.channel")
    private let lock = NSLock()
    private var messages = [Message]()
    private var writing = false
    package init(_ output: FileHandle) {
        self.output = output
        _ = fcntl(output.fileDescriptor,F_SETNOSIGPIPE,1)
    }
    package func send(_ message: Message) {
        lock.lock()
        if message.action == .batch || message.action == .activity {
            messages.removeAll { $0.action == message.action }
        }
        messages.append(message)
        let first = !writing
        writing = true
        lock.unlock()
        if first { queue.async { self.drain() } }
    }
    private func drain() {
        while true {
            lock.lock()
            guard !messages.isEmpty else {
                writing = false; lock.unlock(); return
            }
            let next = messages.removeFirst()
            lock.unlock()
            do {
                var bytes = try JSONEncoder().encode(next)
                bytes.append(10)
                try output.write(contentsOf:bytes)
            } catch {
                lock.lock(); messages.removeAll(); writing = false; lock.unlock()
                return
            }
        }
    }
    package func finish() async {
        await withCheckedContinuation { done in
            queue.async { done.resume() }
        }
    }
    package static func receive(_ input:FileHandle, handler:@escaping @MainActor @Sendable (Message?) -> Void) {
        // FileHandle.AsyncBytes can serialize unrelated pipes. A blocked command
        // stream must never delay the helper's close or its end-of-file event.
        DispatchQueue.global(qos: .utility).async {
            var pending = Data()
            let decoder = JSONDecoder()
            while true {
                let chunk = input.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let end = pending.firstIndex(of: 10) {
                    if let value = try? decoder.decode(Message.self, from: pending[..<end]) {
                        DispatchQueue.main.async { handler(value) }
                    }
                    pending.removeSubrange(...end)
                }
            }
            DispatchQueue.main.async { handler(nil) }
        }
    }
}
