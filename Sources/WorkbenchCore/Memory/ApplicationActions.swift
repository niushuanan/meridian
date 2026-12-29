import AppKit
import Instrument

@MainActor package enum ApplicationActions {
    package enum Exit: Sendable {
        case exited, waiting
        package var message: String {
            switch self {
            case .exited: "应用已退出。"
            case .waiting: "应用仍在运行，请检查是否正在等待保存。"
            }
        }
    }

    private static func live(_ target: ApplicationUsage) -> NSRunningApplication? {
        guard target.canQuit, target.pid > 0, target.pid != getpid(), !target.background,
              !target.path.hasPrefix("/System/Library/"), ProcessTree.info(target.pid) != nil,
              let executable = ProcessTree.executable(target.pid), ProcessTree.outerBundle(executable) == target.path,
              let app = NSRunningApplication(processIdentifier: target.pid), let bundle = app.bundleURL,
              ProcessTree.outerBundle(bundle.path) == target.path, app.activationPolicy != .prohibited,
              !app.isTerminated, app.isFinishedLaunching else { return nil }
        return app
    }

    // A force request must pass an independent confirmation before the final PID/path check.
    package static func quit(_ target: ApplicationUsage, force: Bool = false,
                             confirm: @MainActor (ApplicationUsage) -> Bool = { _ in false }) async throws -> Exit? {
        if force && !confirm(target) { return nil }
        guard let app = live(target) else { throw Problem("应用已退出或状态已变，请重新读取。") }
        guard force ? app.forceTerminate() : app.terminate() else { throw Problem("应用未接受退出请求。") }
        return try await poll {
            guard ProcessTree.info(target.pid) != nil else { return false }
            // Launch Services can mark an app terminated while macOS is still reaping its PID.
            guard let path = ProcessTree.executable(target.pid) else { return true }
            return ProcessTree.outerBundle(path) == target.path
        }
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
