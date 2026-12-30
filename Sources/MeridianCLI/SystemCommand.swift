import AppKit
import Instrument
import WorkbenchCore

extension Meridian {
    static var executable: URL {
        var size = UInt32(PATH_MAX)
        var buffer = [CChar](repeating: 0, count: Int(size))
        let path = _NSGetExecutablePath(&buffer, &size) == 0
            ? buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : CommandLine.arguments[0]
        return URL(fileURLWithPath: path).resolvingSymlinksInPath()
    }

    func open(_ tab: String, options: Record = [:]) async throws -> Record {
        let tab = tab == "home" ? WorkbenchConfig.current.home : tab
        var link = URLComponents()
        link.scheme = "meridian"
        link.host = tab
        let fields = ["id", "period", "offset", "hours", "project"]
        let query = fields.compactMap { key in options[key].map { URLQueryItem(name: key, value: String(describing: $0)) } }
        if !query.isEmpty { link.queryItems = query }
        guard Message.destination(tab) != nil, let url = link.url else { throw Failure.usage }
        if args.has("dry-run") { return ["tab": tab, "opened": false] }
        let app = Self.executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard !isolated, app.lastPathComponent == "Meridian.app", app.exists else {
            throw Failure(3, "app_unavailable", "没有可打开的 Meridian 应用。", "请从签名包中安装命令。")
        }
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())
        return ["openedTab": tab, "opened": true]
    }

    func memory(top: Int) async throws -> Record {
        let sample = try await MemorySample.read()
        var result = system(sample.system)
        result["topApps"] = sample.apps.sorted { $0.bytes > $1.bytes }.prefix(top).map { app -> Record in
            ["name": Output.safe(app.name), "bytes": app.bytes, "processes": app.processes.count]
        }
        return result
    }
    private func system(_ memory: PhysicalMemory) -> Record {
        ["usedBytes": memory.used, "availableBytes": memory.remainingBytes, "totalBytes": memory.total,
         "swapUsedBytes": memory.swapUsed as Any? ?? NSNull(), "swapTotalBytes": memory.swapTotal as Any? ?? NSNull(),
         "totalGB": Double(memory.total) / 1e9, "usedGB": Double(memory.used) / 1e9, "pressure": memory.pressure]
    }

    func status() async throws -> Record {
        let current = currentAccount(store.discover())
        var data: Record = ["version": Self.version, "account": current, "quota": current["windows"] ?? [],
                            "memory": system(try PhysicalMemory.read())]
        if !root.appending(path: "history.bin").exists && WorkbenchConfig.current.usage.sources.isEmpty {
            data["todayToken"] = 0
            data["costUSD"] = 0
        } else if let today = try? await report(range: "today") {
            data["todayToken"] = today.total.tokens
            data["costUSD"] = today.total.cost
        } else {
            data["todayToken"] = NSNull()
            data["notice"] = "本机账本尚未就绪。"
        }
        data["pipelineActive"] = try ledger.active().count
        return data
    }
}
