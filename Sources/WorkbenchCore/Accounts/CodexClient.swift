import AppKit
import Instrument

package enum CodexClient {
    package static let identifier = "com.openai.codex"
    static let app = URL(fileURLWithPath:"/Applications/ChatGPT.app")
    static let executable = app.appending(path:"Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")

    // Check only process names. Never read process environments, command lines or user conversations.
    private static func processRunning(serverOnly: Bool) -> Bool {
        let n = proc_listallpids(nil,0)
        guard n > 0 else { return !serverOnly }
        var pids = [Int32](repeating:0,count:Int(n)+64)
        let readCount = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress,Int32($0.count)) }
        guard readCount > 0 else { return !serverOnly }
        var buffer = [CChar](repeating:0,count:128)
        for pid in pids.prefix(Int(readCount)) where pid > 0 {
            let size = proc_name(pid,&buffer,128)
            if size <= 0 { continue }
            let name = String(decoding:buffer.prefix(Int(size)).map { UInt8(bitPattern:$0) },as:UTF8.self)
            if name == "codex" || name == "codex-cli" { return true }
            if !serverOnly && (name == "ChatGPT" || name == "Codex" || name == "Codex (Aperitif)") { return true }
        }
        return false
    }
    static func cliRunning() -> Bool { processRunning(serverOnly: false) }
    static func appServerRunning() -> Bool { processRunning(serverOnly: true) }

    @MainActor package static var desktop: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier:identifier).first { !$0.isTerminated }
    }
    @MainActor package static var desktopLaunchDate: Date? { desktop?.launchDate }
    @MainActor package static func requestQuit() throws {
        if let live = desktop, !live.terminate() { throw Problem("ChatGPT 未接受退出请求，请自行退出或取消预约。") }
    }
    @MainActor package static func reopen() {
        NSWorkspace.shared.openApplication(at:app, configuration:.init())
    }
    @MainActor package static func launchAndWait() async throws {
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
    package static func waitForReady(
        maxAttempts: Int = 160, stableChecks: Int = 10, pollMicroseconds: UInt32 = 250_000,
        isRunning: () -> Bool = appServerRunning, sleep: (UInt32) -> Void = { usleep($0) }
    ) -> Bool {
        var streak = 0
        for attempt in 0..<maxAttempts {
            if isRunning() {
                streak += 1
                if streak >= stableChecks { return true }
            } else {
                streak = 0
            }
            if attempt + 1 < maxAttempts && pollMicroseconds > 0 { sleep(pollMicroseconds) }
        }
        return streak >= stableChecks
    }
    private static func spawn(_ path: String, _ args: [String], env: [String: String]?) -> Int32 {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = args
        if let env { child.environment = env }
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if child.isRunning { child.terminate() } }
        do { try child.run(); child.waitUntilExit(); return child.terminationStatus }
        catch { return -1 }
    }
    package static func queueMessage(
        _ thread: ActiveThread, message: String, codexHome: URL, binary: URL
    ) -> Bool {
        guard ThreadResumer.validID(thread.id), access(binary.path, X_OK) == 0 else { return false }
        var args = ["queue"]
        if !thread.cwd.isEmpty && access(thread.cwd, R_OK | X_OK) == 0 { args += ["-C", thread.cwd] }
        args += ["--thread", thread.id, "--message", message, "--resume"]
        return spawn(binary.path, args, env: environment(codexHome, isolateHome: false)) == 0
    }
    package static func wakeThread(_ id: String) {
        guard ThreadResumer.validID(id) else { return }
        _ = spawn("/usr/bin/open", ["-g", "codex://threads/" + id], env: nil)
    }
    package static func queueResume(
        _ thread: ActiveThread, message: String, codexHome: URL, binary: URL, wake: ((String) -> Void)?
    ) -> Bool {
        guard queueMessage(thread, message: message, codexHome: codexHome, binary: binary) else { return false }
        if let wake { wake(thread.id) } else { wakeThread(thread.id) }
        return true
    }
    static func environment(_ home:URL, isolateHome: Bool) -> [String:String] {
        let allowed = ["PATH","LANG","USER","LOGNAME","TMPDIR","TERM","__CF_USER_TEXT_ENCODING","HOME"]
        var env = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        if isolateHome { env["HOME"] = home.path }
        env["CODEX_HOME"] = home.path
        return env
    }

    @MainActor package static func openCLI(id:String,store:AccountStore) throws {
        let account = try store.credentials(id)
        try account.requireSingleLogin()
        guard try store.currentIdentity().user != account.identity.user else {
            throw Problem("该账号已在使用中，无需另开独立终端。")
        }
        guard FileManager.default.isExecutableFile(atPath:executable.path) else { throw Problem("未找到官方 Codex CLI。") }
        let folder = try store.folder(id)
        let temporary = FileManager.default.temporaryDirectory.appending(path:"codex-\(UUID().uuidString)")
        guard mkdir(temporary.path,0o700) == 0 else { throw Problem("无法准备独立终端。") }
        let command = temporary.appending(path:"Codex.command")
        func quote(_ path:String) -> String { "'" + path.replacingOccurrences(of:"'",with:"'\\''") + "'" }
        // Only paths cross the Terminal boundary. Login rotation stays in this account's own home.
        let source = """
        #!/bin/zsh -f
        /bin/rm -f "$0"
        /bin/rmdir \(quote(temporary.path))
        unset OPENAI_API_KEY CODEX_API_KEY CODEX_ACCESS_TOKEN
        export CODEX_HOME=\(quote(folder.path))
        cd "$HOME" || exit 1
        exec \(quote(executable.path)) -c 'cli_auth_credentials_store="file"'
        """
        try PrivateFile.replace(command,with:Data(source.utf8))
        guard chmod(command.path,0o700) == 0, NSWorkspace.shared.open(command) else {
            unlink(command.path)
            rmdir(temporary.path)
            throw Problem("无法打开终端，请检查终端设置。")
        }
    }
}

@MainActor package final class IsolatedLogin {
    private var process: Process?
    private let store: AccountStore
    private let binary, parent: URL
    private let launch: @MainActor (Process) async throws -> Int32

    package convenience init(_ store: AccountStore) {
        self.init(store, binary: CodexClient.executable,
                  parent: FileManager.default.temporaryDirectory.resolvingSymlinksInPath()) { child in
            try await withCheckedThrowingContinuation { continuation in
                child.terminationHandler = { p in continuation.resume(returning: p.terminationStatus) }
                do { try child.run() } catch { continuation.resume(throwing: error) }
            }
        }
    }

    init(_ store: AccountStore, binary: URL, parent: URL,
         launch: @escaping @MainActor (Process) async throws -> Int32) {
        self.store = store
        self.binary = binary
        self.parent = parent
        self.launch = launch
    }

    package func start() async throws {
        guard process == nil, FileManager.default.isExecutableFile(atPath:binary.path) else {
            throw Problem("未找到可用的官方 Codex 登录程序。")
        }
        // Only a freshly created child of the OS temporary directory belongs to this login.
        // The cleanup path is the same Swift value used for mkdir, never a borrowed C pointer.
        let name = "meridian-login-\(UUID().uuidString)"
        let url = parent.appending(component:name,directoryHint:.isDirectory)
        var created = stat()
        guard mkdir(url.path,0o700) == 0, lstat(url.path,&created) == 0 else {
            throw Problem("无法创建隔离登录目录。")
        }
        defer {
            process = nil
            var current = stat()
            if lstat(url.path,&current) == 0, current.st_dev == created.st_dev,
               current.st_ino == created.st_ino, current.st_mode & S_IFMT == S_IFDIR {
                try? FileManager.default.removeItem(at:url)
            }
        }
        let child = Process()
        child.executableURL = binary
        child.arguments = ["-c","cli_auth_credentials_store=\"file\"","login"]
        child.environment = CodexClient.environment(url, isolateHome: true)
        child.currentDirectoryURL = url
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        process = child
        let status = try await launch(child)
        guard status == 0 else { throw Problem("登录已取消或未完成，原账号保持不变。") }
        _ = try store.importLogin(from:url.appending(path:"auth.json"))
    }
    package func cancel() {
        // Only the isolated login child belongs to us. Never signal the desktop or its servers.
        if let process, process.isRunning { process.terminate() }
    }
}
