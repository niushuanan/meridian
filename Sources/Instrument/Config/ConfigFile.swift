import Foundation
import Synchronization

// Only the editor in WorkbenchCore writes. The menu and the ledger share this read-only view.
package struct ConfigFile: Sendable {
    package static let changed = Notification.Name("app.bigbrother.mac.config.changed")
    package let root: URL
    package var url: URL { root.appending(path: "config.json") }
    package init(root: URL) { self.root = root }
    package init(profile: URL) { self.init(root: profile.appending(path: "Library/Application Support/BigBrother")) }

    private static let cache = Mutex<(URL, FileStamp, WorkbenchConfig)?>(nil)
    package func read() throws -> WorkbenchConfig? {
        guard let stamp = FileStamp(url) else {
            if errno == ENOENT { return nil }
            throw Problem("无法读取工作台配置，请检查文件权限。")
        }
        return try Self.cache.withLock { saved in
            if let saved, saved.0 == url, saved.1 == stamp { return saved.2 }
            let config: WorkbenchConfig
            do { config = try url.decode(WorkbenchConfig.self) }
            catch { throw Problem("工作台配置格式有误，请运行 meridian config doctor 检查。") }
            guard config.version == 1 else { throw Problem("当前版本无法读取这份配置，请先更新 Meridian。") }
            saved = (url, stamp, config)
            return config
        }
    }

    package var value: WorkbenchConfig { (try? read()) ?? WorkbenchConfig() }

    @MainActor package func observe(_ action: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: Self.changed, object: root.path, queue: .main) { _ in
            Task { @MainActor in
                if root.path == LedgerPulse.root.path { WorkbenchConfig.present(nil) }
                action()
            }
        }
    }
}

extension WorkbenchConfig {
    // Prefer explicit roots for storage. UI lookups use the running app's cached snapshot.
    private static let display = Mutex<WorkbenchConfig?>(nil)
    package static var current: WorkbenchConfig {
        display.withLock { snapshot in
            if let snapshot { return snapshot }
            let loaded = ConfigFile(root: LedgerPulse.root).value
            snapshot = loaded
            return loaded
        }
    }

    package static func present(_ config: WorkbenchConfig?) {
        display.withLock { $0 = config }
    }
}
