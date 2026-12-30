import AppKit
import ApplicationServices
import Instrument

package enum ConversationResult: Equatable {
    case opened, needsAccessibility, copied, terminal
}

@MainActor package protocol ConversationExecutor {
    func open(_ url: URL) -> Bool
    func openApplicationURL(_ url: URL, bundleID: String) async throws
    func openTerminal(_ command: URL) async throws
    func activate(bundleID: String) async throws -> pid_t
    var accessibilityTrusted: Bool { get }
    func select(_ source: WorkSource, pid: pid_t) async throws
    func copy(_ text: String)
    func reveal(_ folder: URL)
}

@MainActor private struct DesktopExecutor: ConversationExecutor {
    private var workspace: NSWorkspace { .shared }
    func open(_ url: URL) -> Bool { workspace.open(url) }
    func openApplicationURL(_ url: URL, bundleID: String) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            workspace.open(url, configuration: config) { @Sendable app, error in
                if let error { done.resume(throwing: error) }
                else if app != nil { done.resume() }
                else { done.resume(throwing: Problem("无法打开 Codex，请检查线程 ID 和桌面端。")) }
            }
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { !$0.isTerminated }) {
            if app.isHidden { app.unhide() }
            app.activate(options: .activateAllWindows)
        }
    }
    func openTerminal(_ command: URL) async throws {
        guard let app = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw Problem("找不到终端。")
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            workspace.open([command], withApplicationAt: app, configuration: .init()) { @Sendable _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }
    func activate(bundleID: String) async throws -> pid_t {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { !$0.isTerminated }), !running.isHidden {
            let pid = running.processIdentifier
            let visible = await Task.detached { AntigravityNavigator.hasVisibleWindow(pid) }.value
            try Task.checkCancellation()
            if visible {
                running.activate(options: .activateAllWindows)
                return pid
            }
        }
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
            throw Problem("未找到 Antigravity，请检查客户端是否已安装。")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        return try await withCheckedThrowingContinuation { done in
            workspace.openApplication(at: url, configuration: config) { @Sendable app, error in
                if let app { done.resume(returning: app.processIdentifier) }
                else { done.resume(throwing: error ?? Problem("无法唤起 Antigravity。")) }
            }
        }
    }
    var accessibilityTrusted: Bool { AXIsProcessTrusted() }
    func select(_ source: WorkSource, pid: pid_t) async throws {
        try await AntigravityNavigator(pid: pid, source: source).open()
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    func reveal(_ folder: URL) { workspace.activateFileViewerSelecting([folder]) }
}

@MainActor package struct ConversationActions {
    private let executor: any ConversationExecutor
    private let profile, binary, temporary: URL

    package init() {
        self.init(profile: home, temporary: FileManager.default.temporaryDirectory, executor: DesktopExecutor())
    }

    package init(profile: URL, temporary: URL, executor: any ConversationExecutor) {
        self.executor = executor
        self.profile = profile
        binary = profile.appending(path: ".local/bin/agy")
        self.temporary = temporary
    }

    @discardableResult
    package func open(_ source: WorkSource) async throws -> ConversationResult {
        let config = try ConfigFile(profile: profile).read()
        let agent = (config?.agents ?? WorkClient.builtins).first { $0.client == source.client && $0.enabled }
        if let command = agent?.launchCommand, let name = command.first {
            guard let url = ConfigDetect(profile: profile).executable(name) else { throw Problem("找不到会话启动命令。") }
            let task = Process()
            task.executableURL = url
            task.arguments = Array(command.dropFirst()) + [source.conversation]
            task.standardInput = FileHandle.nullDevice
            try task.run()
            return .opened
        }
        switch agent?.adapter {
        case .codex:
            guard let link = CodexLink(source.conversation) else {
                throw Problem("无法打开 Codex，请检查线程 ID 和桌面端。")
            }
            try await executor.openApplicationURL(link.url, bundleID: CodexClient.identifier)
        case .antigravity:
            let pid = try await executor.activate(bundleID: AntigravityNavigator.bundle)
            try Task.checkCancellation()
            guard executor.accessibilityTrusted else {
                executor.copy(AntigravityTarget(source).clipboardText)
                return .needsAccessibility
            }
            try await executor.select(source, pid: pid)
        default:
            executor.copy(source.conversation)
            return .copied
        }
        return .opened
    }

    package func openAccessibilitySettings() -> Bool {
        executor.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    package func copy(_ text: String) { executor.copy(text) }
    package func revealRepository(_ folder: URL) { executor.reveal(folder) }

    package func openTerminal(_ source: WorkSource) async throws {
        let agents = try ConfigFile(profile: profile).read()?.agents ?? WorkClient.builtins
        guard agents.contains(where: { $0.client == source.client && $0.enabled && $0.adapter == .antigravity }), let link = AntigravityLink(source.conversation) else {
            throw Problem("请先核对 Antigravity 会话 ID。")
        }
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            throw Problem("未找到 ~/.local/bin/agy，请先安装 Antigravity 命令行工具。")
        }
        let directory = temporary.appending(path: "meridian-agy-\(UUID().uuidString)")
        guard mkdir(directory.path, 0o700) == 0 else { throw Problem("无法创建私有启动目录。") }
        let file = directory.appending(path: "Antigravity.command")
        let path = binary.path
        let executable = path.matchesPattern(#"\A[/a-zA-Z0-9_.-]+\z"#)
            ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let script = """
        #!/bin/zsh -f
        /bin/rm -f "$0"
        /bin/rmdir "${0:h}"
        exec \(executable) --conversation '\(link.id)'
        """
        do {
            try PrivateFile.replace(file, with: Data(script.utf8))
            guard chmod(file.path, 0o700) == 0 else { throw Problem("无法设置启动脚本权限。") }
            try await executor.openTerminal(file)
        } catch {
            unlink(file.path)
            rmdir(directory.path)
            throw error
        }
    }
}
