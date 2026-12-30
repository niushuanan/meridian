import Foundation
import Instrument
import Security

extension RuntimeProvider {
    private var credential: String? {
        apiKeyEnv.isEmpty ? nil : ProcessInfo.processInfo.environment[apiKeyEnv]
    }

    var hasCredential: Bool {
        apiKeyEnv.isEmpty || credential?.isEmpty == false
    }

    func validate() throws {
        guard !name.isEmpty else { throw Problem("请填写基座名称。") }
        guard apiKeyEnv.isEmpty || apiKeyEnv.matchesPattern(#"^[A-Za-z_][A-Za-z0-9_]*$"#),
              credentialRef.isEmpty || (apiKeyEnv.isEmpty && credentialRef.hasPrefix("keychain:") && credentialRef.count > 9)
        else { throw Problem("请填写环境变量名或 keychain: 引用，不要填写密钥。") }
        try ConfigPatch.checkCommands(command + [endpoint])
        guard driver == .api else {
            guard command.first?.isEmpty == false, endpoint.isEmpty else { throw Problem("请填写基座的启动命令。") }
            return
        }
        guard let url = URLComponents(string: endpoint), let host = url.host, !host.isEmpty,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, !model.isEmpty
        else { throw Problem("请填写模型和不含凭据的 HTTPS 接口地址。本机服务也可使用 HTTP。") }
    }

    private func apiKey() throws -> String? {
        if credentialRef.isEmpty {
            guard hasCredential else { throw Problem("未找到基座所需的环境变量。") }
            return credential
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Meridian",
            kSecAttrAccount as String: String(credentialRef.dropFirst(9)), kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw Problem("无法读取钥匙串中的基座凭据。") }
        return key
    }

    func request(messages: [[String: String]]) throws -> URLRequest {
        try validate()
        guard var url = URL(string: endpoint) else { throw Problem("请核对基座地址。") }
        if url.lastPathComponent == "v1" { url.append(path: "chat/completions") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = try apiKey() { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = ["model": model, "messages": messages]
        if !effort.isEmpty { body["reasoning_effort"] = effort }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func respond(messages: [[String: String]], installation: HarnessInstallation) async throws -> String {
        if driver == .cli {
            let input = messages.map { $0["content"] ?? "" }.joined(separator: "\n\n")
            let data = try await LocalCommand.run(command, input: Data(input.utf8), profile: installation.profile,
                                                  directory: installation.workspace)
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request(messages: messages))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw Problem("基座请求失败，请检查接口和授权。")
        }
        return try Self.reply(data)
    }

    static func reply(_ data: Data) throws -> String {
        guard let choice = (object(data)?["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any], let text = message["content"] as? String
        else { throw Problem("模型没有返回可读取的回答，请检查接口格式。") }
        return text
    }
}

enum LocalCommand {
    static func run(_ command: [String], input: Data, profile: URL, directory: URL) async throws -> Data {
        guard let name = command.first, let executable = ConfigDetect(profile: profile).executable(name)
        else { throw Problem("找不到已配置的命令，请检查可执行文件路径。") }
        let task = Process(), source = Pipe(), output = Pipe()
        task.executableURL = executable
        task.arguments = Array(command.dropFirst())
        task.currentDirectoryURL = directory
        task.standardInput = source
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try task.run()
        return try await withTaskCancellationHandler {
            let writer = source.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global(qos: .utility).async {
                defer { writer.closeFile() }
                try? writer.write(contentsOf: input)
            }
            let data: Data = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    task.waitUntilExit()
                    continuation.resume(returning: data)
                }
            }
            try Task.checkCancellation()
            guard task.terminationStatus == 0 else { throw Problem("本地命令执行失败，退出码 \(task.terminationStatus)。") }
            return data
        } onCancel: {
            if task.isRunning { task.terminate() }
        }
    }
}
