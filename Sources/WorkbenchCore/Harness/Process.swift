import Foundation
import Instrument
import Synchronization

extension Process {
    // Register before launch so even an immediate exit is buffered until the caller has drained stdout.
    func runTrackingExit() throws -> AsyncStream<Int32> {
        let (status, exit) = AsyncStream<Int32>.makeStream()
        terminationHandler = { child in
            exit.yield(child.terminationStatus)
            exit.finish()
        }
        try run()
        return status
    }
}

struct HarnessInstallation: Sendable {
    let profile: URL
    let cli: URL
    let workspace: URL
    let scope: String?
    let execution: String

    init(_ profile: URL, cli: URL? = nil, workspace: URL? = nil, scope: String? = nil, execution: String = UUID().uuidString) {
        self.profile = profile
        self.workspace = workspace ?? profile.appending(path: "Library/Application Support/BigBrother/Agent", directoryHint: .isDirectory)
        self.scope = scope
        self.execution = execution
        let dir = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
        let sibling = dir.appending(path: "meridian")
        self.cli = cli ?? (sibling.exists ? sibling : profile.appending(path: ".local/bin/meridian")).resolvingSymlinksInPath()
    }

    var toolEnvironment: [String: String] {
        guard let scope else { return ["MERIDIAN_CONTEXT": "interactive"] }
        return ["MERIDIAN_CONTEXT": "collaboration", "MERIDIAN_EXECUTION": scope]
    }

    func server(profile: MCPProfile) -> [String: Any] {
        let args: [String]
        let env: [String: String]
        switch profile {
        case .router:
            args = ["mcp", "--router"]
            env = toolEnvironment
        case .coordinator:
            args = ["mcp", "--coordinator"]
            env = ["MERIDIAN_CONTEXT": "coordinator"]
        case .interactive, .none:
            args = ["mcp"]
            env = toolEnvironment
        }
        return ["name": "meridian", "command": cli.path, "args": args,
                "env": env.map { ["name": $0.key, "value": $0.value] }]
    }
}

final class HarnessProcess: Sendable {
    let task = Process()
    private let errors = Mutex(Data())
    var diagnostic: String {
        let text = errors.withLock { String(decoding: $0, as: UTF8.self) }
        return String(Evidence.redact(text).trimmingCharacters(in: .whitespacesAndNewlines).suffix(400))
    }
    private let input = Pipe()
    let frames: AsyncStream<Data>
    let exitStatus: AsyncStream<Int32>
    var pid: pid_t { task.processIdentifier }

    init(_ install: HarnessInstallation, provider: RuntimeProvider) throws {
        guard let name = provider.command.first, let launcher = ConfigDetect(profile: install.profile).executable(name) else {
            throw Problem("未找到 \(provider.name) 的启动命令，请检查基座配置。")
        }
        try FileManager.default.createDirectory(at: install.workspace, withIntermediateDirectories: true)
        let output = Pipe(), stderr = Pipe()
        let (frames, stream) = AsyncStream.makeStream(of: Data.self)
        self.frames = frames
        task.executableURL = launcher
        task.arguments = Array(provider.command.dropFirst())
        task.currentDirectoryURL = install.workspace
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = install.profile.appending(path: ".local/bin").path + ":/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        task.environment = env
        task.standardInput = input
        task.standardOutput = output
        task.standardError = stderr
        exitStatus = try task.runTrackingExit()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let drains = DispatchGroup()
        let queue = DispatchQueue.global(qos: .utility)
        queue.async(group: drains) { [self] in
            while true {
                let bytes = stderr.fileHandleForReading.availableData
                if bytes.isEmpty { return }
                errors.withLock { tail in
                    tail.append(bytes)
                    if tail.count > 8192 { tail.removeFirst(tail.count - 8192) }
                }
            }
        }
        queue.async(group: drains) {
            let pipe = output.fileHandleForReading
            var buffer = Data()
            while true {
                let incoming = pipe.availableData
                if incoming.isEmpty { break }
                buffer.append(incoming)
                while let index = buffer.firstIndex(of: 10) {
                    if index > buffer.startIndex { stream.yield(Data(buffer[..<index])) }
                    buffer.removeSubrange(...index)
                }
            }
            if !buffer.isEmpty { stream.yield(buffer) }
        }
        drains.notify(queue: queue) { stream.finish() }
    }

    func send(_ frame: [String: Any], versioned: Bool = true) throws {
        var value = frame
        if versioned { value["jsonrpc"] = "2.0" }
        var bytes = try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [task] in
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
    }
}
