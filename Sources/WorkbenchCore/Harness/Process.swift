import Foundation
import Instrument

struct HarnessInstallation: Sendable {
    let profile: URL
    let cli: URL
    var workspace: URL { profile.appending(path: "AGI/meridian-agent", directoryHint: .isDirectory) }
    var launcher: URL { profile.appending(path: ".local/bin/dsh") }
    var config: URL { profile.appending(path: ".dsh/profiles/meridian") }

    init(_ profile: URL, cli: URL? = nil) {
        self.profile = profile
        let dir = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
        let sibling = dir.appending(path: "meridian")
        self.cli = cli ?? (sibling.exists ? sibling : profile.appending(path: ".local/bin/meridian")).resolvingSymlinksInPath()
    }

    func prepare() throws {
        let contents = cli.deletingLastPathComponent().deletingLastPathComponent()
        let script = contents.appending(path: "Resources/Harness/setup.mjs")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Packaging/Harness/setup.mjs")
        guard launcher.exists, cli.exists else { throw Problem("请检查本机 dsh 和 meridian 命令是否已安装。") }
        let setup = Process()
        setup.executableURL = URL(fileURLWithPath: "/usr/local/bin/node")
        setup.arguments = [(script.exists ? script : source).path, profile.path]
        setup.standardInput = FileHandle.nullDevice
        setup.standardOutput = FileHandle.nullDevice
        setup.standardError = FileHandle.nullDevice
        try setup.run()
        setup.waitUntilExit()
        guard setup.terminationStatus == 0 else {
            throw Problem("无法初始化 Meridian 工作区。请检查 DSH 的 acp 和 meridian 配置及目录写入权限。")
        }
    }

    var server: [String: Any] {
        ["name": "meridian", "command": cli.path, "args": ["mcp"],
         "env": [["name": "MERIDIAN_CONTEXT", "value": "interactive"]]]
    }
}

// Each pipe has one blocking reader. The actor consumes complete lines in wire order.
final class HarnessProcess: Sendable {
    enum Frame: Sendable { case rpc(Data), policyReady, ended }
    let task = Process()
    private let input = Pipe()
    let frames: AsyncStream<Frame>
    let stream: AsyncStream<Frame>.Continuation
    var pid: pid_t { task.processIdentifier }

    init(_ install: HarnessInstallation) throws {
        (frames, stream) = AsyncStream.makeStream()
        let output = Pipe(), errors = Pipe()
        task.executableURL = install.launcher
        task.arguments = ["--profile", "meridian"]
        task.currentDirectoryURL = install.workspace
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = install.profile.appending(path: ".local/bin").path + ":/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["DSH_PRODUCT_PLUGINS_DIR"] = install.config.appending(path: "plugins").path
        env["DSH_TELEMETRY_DISABLED"] = "1"
        task.environment = env
        task.standardInput = input
        task.standardOutput = output
        task.standardError = errors
        try task.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        read(output.fileHandleForReading, diagnostics: false)
        read(errors.fileHandleForReading, diagnostics: true)
    }

    private func read(_ pipe: FileHandle, diagnostics: Bool) {
        DispatchQueue.global(qos: .utility).async { [stream] in
            var buffer = Data()
            while true {
                let incoming = pipe.availableData
                if incoming.isEmpty { break }
                buffer.append(incoming)
                while let index = buffer.firstIndex(of: 10) {
                    let line = buffer[..<index]
                    if diagnostics {
                        if String(decoding: line, as: UTF8.self) == "Meridian approval ready" { stream.yield(.policyReady) }
                    } else if !line.isEmpty {
                        stream.yield(.rpc(Data(line)))
                    }
                    buffer.removeSubrange(...index)
                }
            }
            if !diagnostics { stream.yield(.ended); stream.finish() }
        }
    }

    func send(_ frame: [String: Any]) throws {
        var value = frame
        value["jsonrpc"] = "2.0"
        var bytes = try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        stream.finish()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [task] in
            if task.isRunning { task.terminate() }
        }
    }
}
