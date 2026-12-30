import AppKit
import Observation
import Instrument
import WorkbenchCore

@Observable @MainActor final class ConfigState {
    private(set) var value: WorkbenchConfig
    private(set) var error = ""
    private(set) var health: Health?
    private(set) var checking = false
    private(set) var syncing = false
    let store: ConfigStore?
    @ObservationIgnored var clipboard = NSPasteboard.general
    @ObservationIgnored var onChange: ((WorkbenchConfig, WorkbenchConfig) -> Void)?
    @ObservationIgnored private var observers = [NSObjectProtocol]()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var detectTask: Task<Void, Never>?

    init(profile: URL?, root: URL?, initial: WorkbenchConfig? = nil) {
        store = if let profile, let root { ConfigStore(profile: profile, root: root) } else { nil }
        value = initial ?? WorkbenchConfig()
        if initial == nil { reload() }
    }

    func start() {
        guard observers.isEmpty, let store else { return }
        observers = [
            ConfigFile(root: store.root).observe { [weak self] in self?.reload() },
            FactoryLedger(root: store.root).observe(FactoryLedger.skillsChanged) { [weak self] in
                guard let self, !self.syncing else { return }
                self.health = nil
                self.refreshHealthIfNeeded()
            }
        ]
    }

    func stop() {
        active = false
        detectTask?.cancel()
        detectTask = nil
        for observer in observers { DistributedNotificationCenter.default().removeObserver(observer) }
        observers = []
    }

    func setActive(_ visible: Bool) {
        active = visible
        if visible { refreshHealthIfNeeded() }
    }

    private func refreshHealthIfNeeded() {
        guard active, health == nil, !checking, detectTask == nil else { return }
        detectTask = Task {
            defer { detectTask = nil }
            await detect()
        }
    }

    func reload() {
        guard let store else { return }
        if !update({ try store.load() }) { health = nil }
    }

    @discardableResult
    private func update(_ read: () throws -> WorkbenchConfig) -> Bool {
        do {
            let next = try read()
            error = ""
            if next != value {
                if next.agents != value.agents || next.runtime != value.runtime { health = nil }
                let previous = value
                value = next
                if let store, store.root.path == LedgerPulse.root.path { WorkbenchConfig.present(next) }
                onChange?(previous, next)
                refreshHealthIfNeeded()
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func save(syncSchedule: Bool = false, _ edit: (inout WorkbenchConfig) throws -> Void) -> Bool {
        update {
            if let store { return try store.update(syncSchedule: syncSchedule, edit) }
            return try value.edited(edit)
        }
    }

    // Keep the CLI export envelope so absent optional fields are removed on reimport.
    func exportJSON() -> Data? {
        do {
            let config = try store?.load() ?? value
            let document: [String: Any] = ["command": "config.export", "data": try ConfigPatch.fields(config)]
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            error = ""
            return data
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func importJSON(_ data: Data) -> Bool {
        update {
            if let store { return try store.apply(data) }
            let draft = try value.edited { $0 = try ConfigPatch.apply(data, to: $0) }
            try ConfigPatch.validate(draft)
            return draft
        }
    }

    func reset(section: String? = nil) {
        update {
            if let section {
                if let store { return try store.reset(section: section) }
                let clean = try ConfigPatch.fields(WorkbenchConfig())
                guard let field = clean[section] else { throw Problem("找不到该配置分区。") }
                return try ConfigPatch.apply(JSONSerialization.data(withJSONObject: [section: field]), to: value)
            }
            var clean = WorkbenchConfig()
            clean.onboardingDismissed = value.onboardingDismissed
            return try store?.update(resetAll: true) { $0 = clean } ?? clean
        }
    }

    func copySetupPrompt() {
        copy("""
        请帮我配置 Meridian。先运行 meridian config detect --json 和 meridian config show --json。
        补齐本机可用的 AI 引擎和 Agent，保留已有设置，密钥只填环境变量名。
        把变更写成 JSON，传给 meridian config apply --stdin --dry-run --json 预检。通过后去掉 --dry-run，用同一份 JSON 写入。
        最后运行 meridian skill install --target all --json 和 meridian skill check --target all --json，告诉我结果。
        """)
    }

    func copy(_ text: String) {
        clipboard.clearContents()
        error = clipboard.setString(text, forType: .string) ? "" : "无法写入剪贴板。"
    }

    struct Health: Sendable {
        let agents: [String]
        let skills: [String: Bool]
        let available: [String]
        let bridge: Bool
        let issue: String

        init(_ store: ConfigStore) {
            let report = ConfigDetect(profile: store.profile).report(store: store, executable: Bundle.main.executableURL!)
            agents = report["agents"] as? [String] ?? []
            bridge = report["bridge"] as? Bool == true
            issue = report["issue"] as? String ?? ""
            let runtimes = report["runtimes"] as? [[String: Any]] ?? []
            available = runtimes.filter { $0["ready"] as? Bool == true }.map { $0.text("id") }
            var ready = [String: Bool]()
            for row in report["skills"] as? [[String: Any]] ?? [] { ready[row.text("id")] = row["ready"] as? Bool }
            skills = ready
        }
    }

    func detect() async {
        guard let store else { return }
        checking = true
        defer { checking = false }
        let before = value
        let report = await Task.detached(priority: .utility) { Health(store) }.value
        if !Task.isCancelled, value.agents == before.agents, value.runtime == before.runtime { health = report }
    }

    func syncSkills() async {
        guard let store, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            try await Task.detached(priority: .utility) {
                let agents = try store.load().agents
                let skills = SkillInstallation(profile: store.profile, executable: Bundle.main.executableURL!, agents: agents)
                let clients = skills.clients
                guard !clients.isEmpty else { throw Problem("请先为启用的 Agent 设置 Skill 目录。") }
                guard !skills.duplicate else { throw Problem("共享目录里已有同名 Skill，请先确认保留哪个版本。") }
                try skills.install(clients)
                guard clients.allSatisfy(skills.ready) else { throw Problem("有 Skill 未同步，请核对各 Agent 的目录。") }
                DistributedNotificationCenter.default().postNotificationName(FactoryLedger.skillsChanged,
                    object: FactoryLedger(root: store.root).channel, userInfo: nil, deliverImmediately: true)
                let missing = agents.filter { $0.enabled && $0.skillDir.isEmpty }.map(\.name)
                if !missing.isEmpty { throw Problem("请为 \(missing.joined(separator: "、")) 填写 Skill 目录，再同步。") }
            }.value
            error = ""
        } catch { self.error = error.localizedDescription }
        await detect()
    }
}
