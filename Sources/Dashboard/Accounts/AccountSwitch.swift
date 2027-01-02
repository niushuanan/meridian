import Foundation
import Instrument
import WorkbenchCore

extension AccountState {
    var prompting: Bool { prompt != nil || relayPrompt != nil || relayRemovePrompt != nil }
    var relayBusy: Bool { working || prompting || !pending.isEmpty }
    func dismissPrompt() {
        if prompt != nil { prompt = nil }
        if relayPrompt != nil { relayPrompt = nil }
        if relayRemovePrompt != nil { relayRemovePrompt = nil }
    }

    func chooseRelay(_ card: RelayCard, remove: Bool = false) {
        guard !relayBusy, card.id != list.activeRelayID, remove || !card.needsProxy else { return }
        if remove { relayRemovePrompt = card; return }
        relayPrompt = card
        note = ""
    }

    func confirmRelayRemoval(_ relay: RelayCard) {
        guard let store, relayRemovePrompt?.id == relay.id, pending.isEmpty else { return }
        perform {
            try await Task.detached { try store.removeRelay(relay.id) }.value
            self.note = "已从 cc-switch 永久移除 \(relay.name)。"
        }
    }

    func confirmRelay(_ relay: RelayCard) {
        guard relayPrompt?.id == relay.id else { return }
        change(relay.id, relay: true, policy: policy, restart: policy != .later && CodexClient.desktop != nil)
    }

    func restoreOfficial() {
        guard let target = list.current ?? list.saved.first else {
            note = "请先添加一个官方账号。"
            return
        }
        if list.current == nil || (policy == .confirm && CodexClient.desktop != nil) {
            choose(target)
        } else {
            confirm(target, policy: policy, restart: policy == .restart && CodexClient.desktop != nil)
        }
    }

    func choose(_ card: LoginCard, _ action: AccountIntent = .change) {
        if card.current && action != .rename { return }
        dismissPrompt()
        draft = aliases[card.id] ?? ""
        intent = action
        prompt = card
        note = ""
    }

    func saveAlias(_ card: LoginCard) {
        let alias = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        aliases[card.id] = alias.isEmpty ? nil : alias
        preferences?.set(aliases, forKey: "account-labels")
        prompt = nil
        publish()
    }

    func backup(_ card: LoginCard, remove: Bool = false) {
        guard let store else { return }
        perform {
            try store.backupSaved(card.id, remove: remove)
            if remove { self.draft = ""; self.saveAlias(card) }
            self.note = remove ? "已备份并移除这个本地账号。" : "已保存一份 0600 备份。"
        }
    }

    func openCLI(_ card: LoginCard) {
        guard let store else { return }
        do {
            try CodexClient.openCLI(id: card.id, store: store)
            prompt = nil
            note = "已请求打开独立终端，桌面登录保持不变。"
        } catch { note = error.localizedDescription }
    }

    func confirm(_ card: LoginCard, policy choice: SwitchPolicy, restart: Bool = false) {
        change(card.id, relay: false, policy: choice, restart: restart)
    }

    private func change(_ id: String, relay: Bool, policy: SwitchPolicy, restart: Bool) {
        guard let coordinator else { return }
        perform {
            let mode: SwitchPolicy = restart ? .restart : policy == .later ? .later : .confirm
            let result = try await coordinator.change(id, relay: relay, mode: mode)
            switch result {
            case .replaced:
                let resumed = await coordinator.lastResume
                self.changed(reopen: false, relay: relay, resumed: resumed)
            case .alreadyActive:
                self.pending = ""
                self.note = relay ? "该中转站已在使用中。" : "该账号已在使用中。"
            case .needsChoice, .queued:
                if result == .needsChoice { try await coordinator.schedule(id, reopen: restart, relay: relay) }
                self.pending = id
                self.publish(.queued)
            case .cancelled: break
            }
        }
    }

    func cancel() {
        guard let coordinator else { return }
        perform {
            try await coordinator.cancel()
            self.pending = ""
            self.note = "已取消预约。"
            self.publish(.cancelled)
        }
    }

    func resume() async {
        guard let coordinator, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            switch try await coordinator.resumeIfReady() {
            case .replaced(let reopen):
                let isRelay = list.relays.contains { $0.id == pending }
                var resumed = ThreadResumer.empty
                if reopen {
                    do { try await CodexClient.launchAndWait() }
                    catch { CodexClient.reopen() }
                    if !isRelay { resumed = await coordinator.deliverDeferredResume() }
                }
                changed(reopen: false, relay: isRelay, resumed: resumed)
            case .queued: return
            case .alreadyActive, .cancelled, .needsChoice: break
            }
        } catch { note = error.localizedDescription; publish(.failed) }
        await load()
    }

    private func changed(reopen: Bool, relay: Bool, resumed: ResumeReport = ThreadResumer.empty) {
        if reopen { CodexClient.reopen() }
        let total = resumed.resumed.count + resumed.failed.count
        if relay {
            note = "已切换到中转站。请新开对话，原官方对话已保留。"
        } else if total > 0 {
            note = resumed.failed.isEmpty
                ? "已切换并复核官方登录，已自动续跑 " + String(resumed.resumed.count) + " 条运行中对话。"
                : "已切换并复核官方登录，已自动续跑 " + String(resumed.resumed.count) + "/" + String(total) + " 条运行中对话，其余已入队或请手动继续。"
        } else {
            note = "已切换并复核官方登录。请在 Codex 内确认当前账号。"
        }
        pending = ""
        publish(.changed)
    }

}
