import AppKit
import Instrument

@MainActor package enum ApplicationActions {
    package enum Exit: Sendable {
        case exited, waiting
        package func message(for name: String) -> String {
            switch self {
            case .exited: "\(name) 已退出。"
            case .waiting: "\(name) 仍在运行，请检查是否正在等待保存。"
            }
        }
    }

    private static func live(_ target: ApplicationUsage) -> NSRunningApplication? {
        guard target.canQuit, target.pid > 0, target.pid != getpid(), !target.background,
              !target.path.hasPrefix("/System/Library/"), let main = target.mainProcess, AuditSignal.isCurrent(main),
              let executable = ProcessTree.executable(target.pid), ProcessTree.outerBundle(executable) == target.path,
              let app = NSRunningApplication(processIdentifier: target.pid), let bundle = app.bundleURL,
              ProcessTree.outerBundle(bundle.path) == target.path, app.activationPolicy != .prohibited,
              !app.isTerminated, app.isFinishedLaunching else { return nil }
        return app
    }

    // A force request must pass an independent confirmation before the final PID/path check.
    package static func quit(_ target: ApplicationUsage, process: MemoryProcess? = nil, force: Bool = false,
                             confirm: @MainActor (ApplicationUsage) -> Bool = { _ in false }) async throws -> Exit? {
        if force && !confirm(target) { return nil }
        guard let app = live(target), let chosen = process ?? target.mainProcess,
              target.processes.contains(where: { $0.id == chosen.id }) else {
            throw Problem("应用已退出或状态已变，请重新读取。")
        }
        if !force && chosen.pid == target.pid {
            // Let a document app ask the user to save before quitting.
            guard AuditSignal.isCurrent(chosen), app.terminate() else { throw Problem("应用未接受退出请求。") }
        } else {
            try AuditSignal.send(chosen, force: force)
        }
        return try await poll { AuditSignal.isCurrent(chosen) }
    }

    static func poll(timeout: Duration = .seconds(7), isRunning: () -> Bool) async throws -> Exit {
        let deadline = ContinuousClock.now + timeout
        while isRunning() {
            if ContinuousClock.now >= deadline { return .waiting }
            try await Task.sleep(for: .milliseconds(200))
        }
        return .exited
    }
}
