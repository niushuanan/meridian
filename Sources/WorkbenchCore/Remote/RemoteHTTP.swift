import Foundation
import Network
import Instrument

// One bounded HTTP request per connection. No files, redirects, cookies or cross-origin access.
@MainActor final class RemoteHTTP {
    let connection: NWConnection
    var resume: ((Bool) -> Void)?
    private var buffer = Data()

    private var timeoutTask: DispatchWorkItem?

    init(_ connection: NWConnection, server: RemoteApprovalServer) {
        self.connection = connection
        connection.stateUpdateHandler = { [weak server, weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled:
                    self?.timeoutTask?.cancel()
                    self?.connection.cancel()
                    server?.connections.removeAll { $0 === self }
                default: break
                }
            }
        }
        connection.start(queue: .main)
        read(server)
        scheduleTimeout(seconds: 22)
    }

    func scheduleTimeout(seconds: Double) {
        timeoutTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            if let resume = self?.resume { resume(true) }
            else { self?.connection.cancel() }
        }
        timeoutTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func read(_ server: RemoteApprovalServer) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak server] data, _, end, error in
            MainActor.assumeIsolated {
                guard let self, let server else { return }
                guard let data, error == nil, server.enabled else { self.connection.cancel(); return }
                self.buffer += data
                if self.buffer.count > 65536 { self.reply(413); return }
                if !self.parse(server) {
                    if end { self.reply(400) } else { self.read(server) }
                }
            }
        }
    }

    private func parse(_ server: RemoteApprovalServer) -> Bool {
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else { return false }
        let lines = String(decoding: buffer[..<separator.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        var headers = [String: String]()
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { reply(400); return true }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard request.count == 3, headers["transfer-encoding"] == nil,
              let length = Int(headers["content-length"] ?? "0"), length >= 0 else { reply(400); return true }
        let body = buffer[separator.upperBound...]
        guard body.count >= length else { return false }
        guard body.count == length else { reply(400); return true }
        let route = "\(request[0]) \(request[1])"
        if route == "GET /" { send(200, Data(RemoteApprovalServer.page.utf8), html: true) }
        else if request[0] == "POST" && headers["content-type"] != "application/json" { reply(400) }
        else { server.serve(self, route: route, headers: headers, body: object(body) ?? [:]) }
        return true
    }

    func reply(_ code: Int, _ data: [String: Any] = [:]) {
        do { send(code, try JSONSerialization.data(withJSONObject: data)) }
        catch { send(500, Data("{}".utf8)) }
    }

    func sendJSON(_ code: Int, _ data: Data) {
        send(code, data, html: false)
    }

    private func send(_ code: Int, _ body: Data, html: Bool = false) {
        timeoutTask?.cancel()
        resume = nil
        let policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'"
        let head = "HTTP/1.1 \(code) \(code < 300 ? "OK" : "Error")\r\n" +
            "Content-Type: \(html ? "text/html" : "application/json"); charset=utf-8\r\n" +
            "Content-Security-Policy: \(policy)\r\nCache-Control: no-store\r\n" +
            "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}
