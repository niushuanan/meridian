import AppKit
import Observation
import Instrument
import WorkbenchCore
import MenuPanel

typealias SwitchPolicy = SwitchSettings.Mode

enum AccountIntent {
    case change, rename, remove
}

@Observable @MainActor final class AccountState {
    let store: AccountStore?
    let antigravity: AntigravityQuota?
    let coordinator: SwitchCoordinator?
    private let login: IsolatedLogin?
    private let reader: QuotaReader?
    let preferences: UserDefaults?
    var menuAddresses = false
    var onUpdate: (Message) -> Void = { _ in }
    private(set) var awaitingList: Bool
    var list = Accounts()
    var now: Date
    @ObservationIgnored var reservationChanged: (() -> Void)?
    var pending = "" {
        didSet { if oldValue.isEmpty != pending.isEmpty { reservationChanged?() } }
    }
    var prompt: LoginCard?
    var intent = AccountIntent.change
    var draft = ""
    var aliases = [String: String]()
    var relayPrompt: RelayCard?
    var relayRemovePrompt: RelayCard?
    private(set) var settings = SwitchSettings()
    private var configStamp: FileStamp?
    private var policyStamp: FileStamp?
    var policy: SwitchPolicy {
        get { settings.switchMode }
        set { updatePolicy { $0.switchMode = newValue } }
    }

    func updatePolicy(_ change: (inout SwitchSettings) -> Void) {
        guard let store else { change(&settings); return }
        do {
            settings = try store.updateSettings {
                if !store.policyFile.exists { $0.switchMode = settings.switchMode }
                change(&$0)
            }
        } catch { note = "未能保存切号策略，请检查本地保管库权限。" }
    }
    var note = ""
    private var writeTask: Task<Void, Never>?
    private var loginTask: Task<Void, Never>?
    var working: Bool { writeTask != nil }
    var signingIn: Bool { loginTask != nil }
    let usageNotice = "单人个人切号 · 不代理不共享，建议单次仅使用一个账号"
    static let autoRefreshInterval: TimeInterval = 300
    static let autoRefreshGrace: TimeInterval = 20
    private var quotaTask: Task<Void, Never>?
    private let wait: @Sendable (Int) async throws -> Void
    private var autoAttempts = [String: Date]()
    private(set) var refreshingID: String?
    var refreshing: Bool { quotaTask != nil }
    var layout = 0
    var hovered: String?
    private var previousAuth: FileStamp?
    private let online: URL?
    var checking = false

    init(store: AccountStore?, online: URL?, now: Date, preferences: UserDefaults?,
         coordinator: SwitchCoordinator? = nil, quotaReader: QuotaReader? = nil,
         wait: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }) {
        self.wait = wait
        self.now = now
        self.online = online
        self.store = store
        antigravity = store.flatMap { AntigravityQuota(profile: $0.codexHome.deletingLastPathComponent()) }
        awaitingList = store != nil
        self.preferences = preferences
        self.coordinator = coordinator ?? store.map(SwitchCoordinator.init)
        login = store.map(IsolatedLogin.init)
        reader = quotaReader ?? store.map { QuotaReader($0) }
        aliases = preferences?.dictionary(forKey: "account-labels") as? [String: String] ?? [:]
    }

    var cards: [LoginCard] { list.cards }
    var fallbackRelay: RelayCard? { settings.preferredRelay(in: list.relays) }

    var lastUpdate: String {
        let time = cards.compactMap { $0.quota?.updated }.min()
        return (time.map { Display.date($0, "MM/dd HH:mm") + " 查询" } ?? "尚未查额度") + " · 每 5 分钟自动刷新"
    }

    private nonisolated static func read(_ store: AccountStore, online: URL?) async -> (Accounts, FileStamp?) {
        let stamp = online.flatMap(FileStamp.init)
        var cards = store.discover()
        for i in cards.saved.indices { cards.saved[i].quota = store.cached(cards.saved[i].id) }
        return (cards, stamp)
    }

    func load() async {
        guard let store else { return }
        let original = list.current
        configStamp = FileStamp(store.config)
        policyStamp = FileStamp(store.policyFile)
        do {
            settings = try store.settings()
            if policyStamp == nil && preferences?.string(forKey: "switch-policy") == "退出后自动切换" {
                settings.switchMode = .later
            }
        } catch { note = "未能读取切号策略，请检查本地保管库。" }
        let (cached, stamp) = await Self.read(store, online: online)
        var fresh = cached
        for i in fresh.saved.indices {
            fresh.saved[i].quota = valid(fresh.saved[i].quota)
            if fresh.saved[i].current { fresh.current = fresh.saved[i] }
        }
        if fresh.current?.saved == false && stamp == previousAuth && original?.saved == false {
            fresh.current?.quota = valid(original?.quota)
        }
        previousAuth = stamp
        list = fresh
        if awaitingList { awaitingList = false }
        pending = await coordinator?.pending ?? ""
        publish()
    }

    private func valid(_ quota: Quota?, at date: Date? = nil) -> Quota? {
        guard var quota else { return nil }
        let cutoff = date ?? now
        quota.windows.removeAll { ($0.reset ?? .distantFuture) <= cutoff }
        return quota.windows.isEmpty ? nil : quota
    }

    func publish(_ status: Message.Status? = nil) {
        var message = Message(.status, .accounts, id: pending)
        message.status = status
        message.accounts = (cards.filter(\.current) + cards.filter { !$0.current }).map { card in
            var item = card.summary
            if menuAddresses && card.email.contains("@") { item.title = card.email }
            return item
        }
        onUpdate(message)
    }

    func tick(_ date: Date, showCountdown: Bool = true, autoRefresh: Bool = false) async {
        if showCountdown { now = date }
        guard let online, let store, !working else { return }
        let expired = cards.contains { card in
            card.quota?.windows.contains { ($0.reset ?? .distantFuture) <= date } == true
        }
        let stamps = await Task.detached(priority: .utility) {
            (FileStamp(online), FileStamp(store.config), FileStamp(store.policyFile))
        }.value
        guard !Task.isCancelled else { return }
        if expired || stamps != (previousAuth, configStamp, policyStamp) {
            now = date
            await load()
        }
        if !pending.isEmpty { await resume() }
        if autoRefresh { refreshIfStale(at: date) }
    }

    func storeCurrent() {
        guard let store else { return }
        perform {
            let id = try store.storeCurrent()
            if let quota = self.list.current?.quota { try store.cache(quota, for: id) }
            self.note = "已保存到本地保管库。"
        }
    }

    func add() {
        guard let login, !signingIn else { return }
        note = "请在浏览器完成登录。当前账号保持不变。"
        loginTask = Task {
            defer { loginTask = nil }
            guard !Task.isCancelled else { return }
            do {
                try await login.start()
                await load()
                note = "新账号已存入保管库。需要使用时再切换。"
            } catch { note = error.localizedDescription }
        }
    }
    func cancelLogin() {
        loginTask?.cancel()
        login?.cancel()
    }

    func finish() async {
        await loginTask?.value
        await writeTask?.value
        await quotaTask?.value
    }

    func refresh() {
        refresh(cards.filter(\.current) + cards.filter { !$0.current })
    }

    func refreshAccount(id: String) {
        guard let card = cards.first(where: { $0.id == id }) else { return }
        refresh([card], id: id)
    }

    func refreshIfStale(at date: Date = Date(), grace: TimeInterval = 0) {
        guard let store, !refreshing, !working, !signingIn else { return }
        let ordered = cards.filter(\.current) + cards.filter { !$0.current }
        let triggerAge = max(0, Self.autoRefreshInterval - grace)
        guard ordered.contains(where: { memoryStale($0, at: date, maxAge: triggerAge) }) else { return }
        syncCachedQuotas(at: date)
        let refreshed = cards.filter(\.current) + cards.filter { !$0.current }
        let batchAge = max(0, Self.autoRefreshInterval - max(grace, Self.autoRefreshGrace))
        let eligible: (LoginCard, TimeInterval) -> Bool = { card, age in
            self.memoryStale(card, at: date, maxAge: age) && store.quotaAllowed(card.id, now: date)
        }
        guard refreshed.contains(where: { eligible($0, triggerAge) }) else { return }
        let targets = refreshed.filter { eligible($0, batchAge) }
        guard !targets.isEmpty else { return }
        for card in targets { autoAttempts[card.id] = date }
        refresh(targets, automatic: true)
    }

    private func memoryStale(_ card: LoginCard, at date: Date, maxAge: TimeInterval) -> Bool {
        if let tried = autoAttempts[card.id], date.timeIntervalSince(tried) < maxAge { return false }
        guard let quota = valid(card.quota, at: date) else { return true }
        return date.timeIntervalSince(quota.updated) >= maxAge
    }

    private func syncCachedQuotas(at date: Date) {
        guard let store else { return }
        var changed = false
        for i in list.saved.indices {
            let id = list.saved[i].id
            guard let cached = valid(store.cached(id), at: date) else { continue }
            let existing = list.saved[i].quota?.updated ?? .distantPast
            if cached.updated > existing {
                list.saved[i].quota = cached
                if list.current?.id == id { list.current?.quota = cached }
                changed = true
            }
        }
        if changed { publish() }
    }

    func stopRefreshing() { quotaTask?.cancel() }

    private func refresh(_ targets: [LoginCard], id: String? = nil, automatic: Bool = false) {
        guard let reader, let store, !refreshing else { return }
        guard !targets.isEmpty else {
            if !automatic { note = "请先登录 Codex 或添加账号。" }
            return
        }
        let authAtStart = previousAuth
        if !automatic { note = "" }
        refreshingID = id
        quotaTask = Task {
            defer { refreshingID = nil; quotaTask = nil }
            var failures = [String]()
            for (index, card) in targets.enumerated() {
                do {
                    if index > 0 { try await wait(Int.random(in: 400...650)) }
                    try Task.checkCancellation()
                    let id = card.id
                    let quota = try await reader.refresh(id, current: card.current)
                    if id == "current", authAtStart != online.flatMap(FileStamp.init) {
                        failures.append("登录发生变化，请重查额度。")
                        continue
                    }
                    if let i = list.saved.firstIndex(where: { $0.id == id }) {
                        list.saved[i].quota = quota
                        try store.cache(quota, for: id)
                    }
                    if list.current?.id == id { list.current?.quota = quota }
                    now = quota.updated
                    publish()
                } catch {
                    if Task.isCancelled { return }
                    failures.append(error.localizedDescription)
                }
            }
            if !automatic {
                note = failures.first.map { "\(failures.count) 项未更新。可用读数已保留。\($0)" } ?? ""
            }
        }
    }

    func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        writeTask = Task {
            defer { writeTask = nil }
            do { try await work(); dismissPrompt() }
            catch {
                relayRemovePrompt = nil
                note = error.localizedDescription
            }
            await load()
        }
    }
}
