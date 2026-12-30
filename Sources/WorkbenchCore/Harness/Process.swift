import Foundation
import Instrument

struct HarnessInstallation: Sendable {
    let profile: URL
    let cli: URL
    var workspace: URL { profile.appending(path: "Library/Application Support/BigBrother/Agent", directoryHint: .isDirectory) }
    var launcher: URL { profile.appending(path: ".local/bin/agy") }

    init(_ profile: URL, cli: URL? = nil) {
        self.profile = profile
        let dir = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
        let sibling = dir.appending(path: "meridian")
        self.cli = cli ?? (sibling.exists ? sibling : profile.appending(path: ".local/bin/meridian")).resolvingSymlinksInPath()
    }

    func server(router: Bool) -> [String: Any] {
        ["name": "meridian", "command": cli.path, "args": router ? ["mcp", "--router"] : ["mcp"],
         "env": [["name": "MERIDIAN_CONTEXT", "value": "interactive"]]]
    }
}

final class HarnessProcess: Sendable {
    let task = Process()
    private let input = Pipe()
    let frames: AsyncStream<Data>
    var pid: pid_t { task.processIdentifier }

    init(_ install: HarnessInstallation) throws {
        guard FileManager.default.isExecutableFile(atPath: install.launcher.path) else {
            throw Problem("请先安装 Antigravity CLI 并登录，再试一次。")
        }
        try FileManager.default.createDirectory(at: install.workspace, withIntermediateDirectories: true)
        let output = Pipe()
        let (frames, stream) = AsyncStream.makeStream(of: Data.self)
        self.frames = frames
        task.executableURL = install.launcher
        task.arguments = ["acp", "--stdio", "--disable-telemetry", "--include-default-customizations=false"]
        task.currentDirectoryURL = install.workspace
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = install.profile.appending(path: ".local/bin").path + ":/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        task.environment = env
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global(qos: .utility).async {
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
            stream.finish()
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
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [task] in
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
    }
}
