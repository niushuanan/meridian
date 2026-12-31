import Foundation
import Instrument

extension WorkbenchConfig {
    package func edited(_ edit: (inout Self) throws -> Void) rethrows -> Self {
        var next = self
        try edit(&next)
        guard projects != next.projects else { return next }
        let names = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.name) })
        for i in next.projects.indices {
            let project = next.projects[i]
            guard let name = names[project.id], !name.isEmpty, name != project.name,
                  !project.aliases.contains(name) else { continue }
            next.projects[i].aliases.append(name)
        }
        return next
    }
}

package struct ConfigStore: Sendable {
    package let profile, root: URL
    package var file: URL { source.url }
    package var monitorFile: URL { MonitorFiles(profile: profile).file }
    private var source: ConfigFile { ConfigFile(root: root) }
    package var revision: String {
        guard let stamp = FileStamp(file) else { return "0" }
        return "\(stamp.device).\(stamp.inode).\(stamp.size).\(stamp.seconds).\(stamp.nanos)"
    }

    package init(profile: URL = home, root: URL? = nil) {
        self.profile = profile
        self.root = root ?? ConfigFile(profile: profile).root
    }

    package func load() throws -> WorkbenchConfig {
        let config = try source.read() ?? ConfigMigration(profile: profile, root: root).seed()
        try ConfigPatch.validate(config)
        return config
    }

    @discardableResult
    package func initialize(dryRun: Bool = false) throws -> WorkbenchConfig {
        if file.exists { return try load() }
        return try update(dryRun: dryRun) { _ in }
    }

    @discardableResult
    package func save(_ config: WorkbenchConfig, ifRevision: String? = nil) throws -> WorkbenchConfig {
        try update(ifRevision: ifRevision) { $0 = config }
    }

    @discardableResult
    package func apply(_ data: Data, dryRun: Bool = false, ifRevision: String? = nil) throws -> WorkbenchConfig {
        try update(dryRun: dryRun, ifRevision: ifRevision) { $0 = try ConfigPatch.apply(data, to: $0) }
    }

    @discardableResult
    package func reset(section: String? = nil) throws -> WorkbenchConfig {
        try update(resetAll: section == nil) { $0 = try ConfigPatch.reset(section: section, in: $0) }
    }

    package func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(load())
    }

    package func monitorConnections(for targets: [MonitorTarget]) throws -> [String: MonitorConnection] {
        try MonitorFiles(profile: profile).connections(for: targets)
    }

    @discardableResult
    package func updateMonitorConnection(for id: String,
                                         _ edit: (inout MonitorConnection) throws -> Void) throws -> MonitorConnection {
        try withWriteLock {
            try MonitorFiles(profile: profile).updateConnection(for: id, in: load().monitor, edit)
        }
    }

    @discardableResult
    package func update(dryRun: Bool = false, ifRevision: String? = nil, resetAll: Bool = false,
                        syncSchedule: Bool = false, _ edit: (inout WorkbenchConfig) throws -> Void) throws -> WorkbenchConfig {
        func perform() throws -> WorkbenchConfig {
            if let ifRevision, ifRevision != revision { throw Problem("配置刚刚更新，请重新读取后再修改。") }
            let old: WorkbenchConfig
            do { old = try load() }
            catch {
                // A confirmed full reset can repair a malformed file without guessing its external targets.
                guard resetAll, file.exists else { throw error }
                old = WorkbenchConfig()
            }
            let next = try old.edited(edit)
            try ConfigPatch.validate(next)
            // An external job can change while config.json stays the same. Only an explicit
            // schedule edit should reconcile the job in that case.
            let changed = resetAll || !file.exists || old != next
            guard !dryRun, changed || syncSchedule else { return next }
            let monitor = MonitorFiles(profile: profile)
            try monitor.commit(from: old.monitor, to: next.monitor, syncSchedule: syncSchedule) {
                if changed { try PrivateFile.replace(file, with: JSONEncoder().encode(next)) }
            }
            if root.path == LedgerPulse.root.path { WorkbenchConfig.present(next) }
            DistributedNotificationCenter.default().postNotificationName(ConfigFile.changed, object: root.path,
                                                                          userInfo: nil, deliverImmediately: true)
            return next
        }
        if dryRun { return try perform() }
        return try withWriteLock(perform)
    }

    private func withWriteLock<T>(_ perform: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try PrivateFile.lock(root.appending(path: "config.lock"), wait: true, perform)
    }
}
