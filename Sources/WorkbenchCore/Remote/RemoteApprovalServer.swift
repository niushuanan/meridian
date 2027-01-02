import Foundation
import Instrument
import Network
import Observation
import Security

@MainActor @Observable package final class RemoteApprovalServer {
    package struct Device: Identifiable {
        package let id, name: String
        fileprivate let token: Data
        package fileprivate(set) var allowed = false
    }

    package internal(set) var port: UInt16 = 47837
    var codexDesktop: (any CodexDesktopBridge)?
    package private(set) var devices = [Device]()
    package private(set) var code = ""
    package private(set) var issue = ""
    package private(set) var network = ""
    package var enabled: Bool { listener != nil }
    private var listener: NWListener?
    private let center: ApprovalCenter
    let profile: URL?
    @ObservationIgnored var connections = [RemoteHTTP]()
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var expires = ContinuousClock.now
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var probe: Task<Void, Never>?
    @ObservationIgnored private var seq = 1

    package init(_ center: ApprovalCenter, profile: URL?) {
        self.center = center
        self.profile = profile
    }

    package func start() {
        guard !enabled, let port = NWEndpoint.Port(rawValue: port) else { return }
        issue = ""
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        self.renew()
                        self.observeApprovals(listener)
                        self.observer = self.center.ledger?.observe { [weak self] in self?.changed() }
                        self.probe = Task {
                            let result = await Self.tailscale(self.profile)
                            if !Task.isCancelled { self.network = result }
                        }
                    case .failed(let error), .waiting(let error):
                        self.stop()
                        self.issue = "无法开启手机遥控 · " + error.localizedDescription
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { connection.cancel(); return }
                    self.connections.append(RemoteHTTP(connection, server: self))
                }
            }
            listener.start(queue: .main)
        } catch { issue = error.localizedDescription }
    }

    package func stop() {
        listener?.cancel()
        listener = nil
        timer?.cancel()
        probe?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        for client in connections { client.connection.cancel() }
        connections.removeAll()
        devices.removeAll()
        code = ""
        network = ""
        issue = ""
    }

    private func random(_ count: Int) -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            issue = "未能生成随机凭据，请重新开启手机遥控。"
            return nil
        }
        return Data(bytes)
    }

    package func renew(at now: ContinuousClock.Instant = .now) {
        guard enabled, let data = random(4) else { return }
        timer?.cancel()
        expires = now + .seconds(300)
        code = String(format: "%08u", data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } % 100_000_000)
        timer = Task { [expires] in
            do { try await Task.sleep(until: expires, clock: .continuous) } catch { return }
            code = ""
        }
    }

    private func matches(_ a: Data, _ b: Data) -> Bool {
        guard !a.isEmpty, a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(a, b) { difference |= left ^ right }
        return difference == 0
    }

    package func allow(_ id: String) {
        guard let i = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[i].allowed = true
        changed()
    }

    package func revoke(_ id: String) {
        devices.removeAll { $0.id == id }
        changed()
    }

    private func observeApprovals(_ listener: NWListener) {
        withObservationTracking { _ = center.items } onChange: { [weak self, weak listener] in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { return }
                self.observeApprovals(listener)
                self.changed()
            }
        }
    }

    private func changed() {
        seq += 1
        for client in connections { client.resume?(false) }
    }

    func serve(_ client: RemoteHTTP, route: String, headers: [String: String], body: [String: Any]) {
        if route == "POST /pair" {
            guard .now < expires, matches(Data(code.utf8), Data(body.text("code").utf8)) else { client.reply(401); return }
            guard let token = random(32) else { client.reply(500); return }
            code = ""
            timer?.cancel()
            let agent = headers["user-agent"] ?? ""
            let kind = ["iPhone", "iPad", "Android", "Mac"].first { agent.contains($0) } ?? "浏览器"
            let id = UUID().uuidString
            let name = kind + " · " + id.prefix(4)
            devices.append(Device(id: id, name: name, token: token))
            client.reply(202, ["token": token.base64EncodedString(), "name": name])
            return
        }
        guard let auth = headers["authorization"], auth.hasPrefix("Bearer "),
              let token = Data(base64Encoded: String(auth.dropFirst(7))),
              let device = devices.first(where: { matches($0.token, token) }) else { client.reply(401); return }
        let id = device.id
        if route == "GET /state" || route.hasPrefix("GET /state?after=") {
            if Int(route.dropFirst("GET /state?after=".count)) == seq {
                client.resume = { [weak self, weak client] timeout in
                    guard let self, let client else { return }
                    if timeout && device.allowed { client.reply(200, ["seq": self.seq]) }
                    else { self.snapshot(client, id) }
                }
            } else { snapshot(client, id) }
            return
        }
        guard device.allowed else { client.reply(401); return }
        if route.hasPrefix("GET /agent/") || route.hasPrefix("POST /agent/") {
            serveAgent(client, route: route, body: body)
            return
        }
        guard route == "POST /decision" else { client.reply(404); return }
        let key = body.text("id"), action = body.text("decision")
        guard action == "allow" || action == "deny" else { client.reply(400); return }
        center.decide(key, action == "allow" ? .once : .reject)
        client.resume = { [weak self, weak client] timeout in
            guard let self, let client else { return }
            guard devices.contains(where: { $0.id == id }) else { client.reply(401); return }
            guard let item = center.items.first(where: { $0.id == key }) else { client.reply(409); return }
            if item.status == .sending && !timeout { return }
            client.reply(item.status == .sending ? 202 : 200, ["result": item.statusText])
        }
        client.resume?(false)
    }

    private func snapshot(_ client: RemoteHTTP, _ id: String) {
        client.resume = nil
        guard let device = devices.first(where: { $0.id == id }) else { client.reply(401); return }
        guard device.allowed else { client.reply(202, ["seq": seq, "name": device.name]); return }
        Task { [seq] in
            do {
                let tasks = try await Task.detached { [ledger = center.ledger] in try ledger?.active() ?? [] }.value
                guard devices.contains(where: { $0.id == id }) else { client.reply(401); return }
                let work = tasks.map { ["project": $0.project, "title": Evidence.redact($0.title), "state": $0.state.label, "client": $0.client.name] }
                // Only live requests carry commands. An open phone can settle its existing cards by ID.
                var approvals = [[String: Any]](), receipts = [String: String]()
                for item in center.items {
                    if item.status.active { approvals.append(item.mobile) }
                    else { receipts[item.id] = item.status.label }
                }
                client.reply(200, ["seq": seq, "tasks": work, "approvals": approvals, "receipts": receipts, "agentEnabled": profile != nil])
            } catch { client.reply(503) }
        }
    }

    private static func tailscale(_ profile: URL?) async -> String {
        guard let profile else { return "仅本机可用" }
        let config = ConfigDetect(profile: profile)
        guard let tool = config.executable("tailscale") ?? config.executable("/Applications/Tailscale.app/Contents/MacOS/Tailscale")
        else { return "未安装 Tailscale，目前仅本机可用" }
        guard let data = try? await LocalCommand.run([tool.path, "status", "--json"], input: Data(), profile: profile,
                                                     directory: profile, timeout: .seconds(2)),
              let status = object(data), status.text("BackendState") == "Running" else { return "未连接 Tailscale，目前仅本机可用" }
        let name = (status["Self"] as? [String: Any])?.text("DNSName").trimmingCharacters(in: .init(charactersIn: ".")) ?? ""
        return name.isEmpty ? "已连接 Tailscale" : "配置后用手机访问 https://" + name
    }
}

extension ApprovalItem {
    var mobile: [String: Any] {
        let detail = [directory, text].compactMap { $0 }
        let preview = detail.map(\.preview).joined(separator: "\n")
        return ["id": id, "source": source, "project": local ? "⌘K" : project,
                "title": call.title, "preview": preview, "status": statusText, "pending": status == .pending,
                "full": detail.contains(where: \.clipped) ? detail.map(\.full).joined(separator: "\n") : "",
                "warning": detail.map(\.warning).filter { !$0.isEmpty }.joined(separator: " · ")]
    }
}
