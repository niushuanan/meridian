import Foundation
import Darwin
import Instrument

// Read each chunk before waiting for termination. Git history can be much larger than a pipe.
struct EfficiencyProcess: Sendable {
    let profile: URL
    let deadline: DispatchTime
    let name: String

    init(_ name: String, profile: URL, seconds: Double) {
        self.name = name
        self.profile = profile
        deadline = .now() + seconds
    }

    var remaining: Double {
        let now = DispatchTime.now().uptimeNanoseconds
        return deadline.uptimeNanoseconds > now ? Double(deadline.uptimeNanoseconds - now) / 1e9 : 0
    }

    func output(_ arguments: [String], allowMissing: Bool = false, stdin: Data? = nil) throws -> Data {
        var data = Data()
        let status = try stream(arguments, stdin: stdin) { chunk in
            guard data.count + chunk.count < 4_194_304 else { throw Problem("\(name) 返回的数据过大。") }
            data.append(chunk)
        }
        if status != 0 {
            if allowMissing && (status == 1 || status == 2) { return Data() }
            throw Problem(name == "git" ? "无法读取 Git 仓库，请检查工作区路径。" : "\(name) 请求失败，请检查登录状态和仓库读取权限。")
        }
        return data
    }

    func stream(_ arguments: [String], stdin: Data? = nil, consume: (Data) throws -> Void) throws -> Int32 {
        try Task.checkCancellation()
        let timeout = Problem("\(name) 读取超时，稍后可重新同步。")
        guard remaining > 0 else { throw timeout }
        guard let executable = name == "git" ? URL(fileURLWithPath: "/usr/bin/git") : ConfigDetect(profile: profile).executable(name)
        else { throw Problem("未找到 \(name)，请先安装并登录。") }
        let task = Process(), pipe = Pipe(), exit = DispatchSemaphore(value: 0)
        task.executableURL = executable
        task.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = profile.path
        env["PATH"] = profile.appending(path: ".local/bin").path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        env["GH_PROMPT_DISABLED"] = "1"
        env["GIT_DIR"] = nil
        env["GIT_WORK_TREE"] = nil
        if let stdin {
            // The system Git credential helper reads its host/account selector on standard input.
            env = ["HOME": profile.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GIT_TERMINAL_PROMPT": "0"]
            let query = Pipe()
            try query.fileHandleForWriting.write(contentsOf: stdin)
            try query.fileHandleForWriting.close()
            task.standardInput = query
        } else { task.standardInput = FileHandle.nullDevice }
        task.environment = env
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { _ in exit.signal() }
        do { try task.run() } catch { throw Problem("无法启动 \(name)。") }
        defer {
            if task.isRunning {
                let pid = task.processIdentifier
                kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
            }
            try? pipe.fileHandleForReading.close()
        }
        var input = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var bytes = [UInt8](repeating: 0, count: 32768)
        while true {
            try Task.checkCancellation()
            guard remaining > 0 else { throw timeout }
            let ready = poll(&input, 1, Int32(min(150, ceil(remaining * 1000))))
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw Problem("无法读取 \(name) 输出。") }
            let count = read(input.fd, &bytes, bytes.count)
            if count == 0 { break }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Problem("无法读取 \(name) 输出。") }
            try consume(Data(bytes.prefix(count)))
        }
        guard exit.wait(timeout: deadline) == .success else { throw timeout }
        return task.terminationStatus
    }
}
