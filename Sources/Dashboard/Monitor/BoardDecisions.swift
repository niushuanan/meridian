import AppKit
import Instrument
import WorkbenchCore

extension BoardState {
    struct Request {
        let pin: BoardPin
        let route: BoardRoutePlan
        let note: String
    }

    private var dispatcher: BoardDispatcher? {
        guard let profile, let ledger else { return nil }
        return BoardDispatcher(profile: profile, root: ledger.directory.deletingLastPathComponent(), workspace: workspacePath)
    }

    var inputBlocked: Bool { workspace?.tourActive == true || tool != nil || production != nil || preview != nil || editor != nil || sending }

    func escape() -> Bool {
        if production != nil { production = nil }
        else if preview != nil { preview = nil }
        else if tool != nil { tool = nil }
        else if editor != nil { editor = nil }
        else if dossierOpen { dossierOpen = false }
        else { return false }
        return true
    }

    func step(_ delta: Int) {
        guard !inputBlocked, mode == .carousel else { return }
        let list = cards
        guard list.count > 1, selection != nil || list.first?.status == .unread else { return }
        let index = list.firstIndex { $0.id == selection } ?? 0
        selection = list[(index + delta + list.count) % list.count].id
        position += delta
    }

    var collaborationChoices: [BoardCollabMode] {
        var choices = config.collaboration.loops.map { BoardCollabMode(rawValue: $0.id) }
        if BoardCollabMode.preferred(config).rawValue.isEmpty { choices.insert(.init(rawValue: ""), at: 0) }
        return choices
    }

    func loopName(_ mode: BoardCollabMode) -> String {
        config.collaboration.loops.first { $0.id == mode.rawValue }?.name ?? (mode.rawValue.isEmpty ? "自由协作" : mode.rawValue)
    }

    func receiver(_ plan: BoardRoutePlan) -> AgentProfile? {
        if let id = plan.agentID, !id.isEmpty { return config.agents.identity(WorkClient(rawValue: id)) }
        return config.dispatchAgent
    }

    func route(for pin: BoardPin) -> BoardRoutePlan {
        (routes[pin.id] ?? pin.route).targeting(config, defaultWorkspace: workspacePath)
    }

    func skip(_ pin: BoardPin) {
        guard !inputBlocked, current?.id == pin.id else { return }
        let pending = cards.filter { $0.status == .unread }
        guard pending.count > 1, let i = pending.firstIndex(where: { $0.id == pin.id }) else {
            flash("只剩这一项待审阅")
            return
        }
        deferred.removeAll { $0 == pin.id }
        deferred.append(pin.id)
        advance(to: pending[(i + 1) % pending.count].id)
    }

    private func advance(to next: String?) {
        editor = nil
        dossierOpen = false
        selection = next
        position += 1
    }

    private func successor(of pin: BoardPin) -> String? {
        let pending = cards.filter { $0.status == .unread }
        guard pending.count > 1, let i = pending.firstIndex(where: { $0.id == pin.id }) else { return nil }
        return pending[(i + 1) % pending.count].id
    }

    func submit(_ pin: BoardPin) {
        guard !sending, production == nil, pin.status == .unread, current?.id == pin.id else { return }
        if let pending = pendingDispatches[pin.id] {
            guard checkingReceipt != pending.requestID else { return }
            deliver(pin, note: pending.note) { try await $0.checkReceipt(for: pending) }
            return
        }
        if editor == .reason {
            decline(pin)
            return
        }
        let note = editor == .note ? (notes[pin.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if editor == .note && note.isEmpty { return }
        let request = Request(pin: pin, route: route(for: pin), note: note)
        if pin.prodAction.isEmpty { execute(request, codeOnly: true) }
        else { production = request }
    }

    func confirm(codeOnly: Bool) {
        guard let request = production else { return }
        production = nil
        execute(request, codeOnly: codeOnly)
    }

    private func execute(_ request: Request, codeOnly: Bool) {
        deliver(request.pin, note: request.note) { dispatcher in
            try await dispatcher.dispatchExecuteVerified(pin: request.pin, userNote: request.note,
                                                         routeOverride: request.route, codeOnly: codeOnly)
        }
    }

    func checkPendingReceipts() async {
        guard visible, !sending, checkingReceipt == nil, !pendingDispatches.isEmpty, let dispatcher else { return }
        defer { checkingReceipt = nil }
        for (id, pending) in pendingDispatches {
            guard !Task.isCancelled, !sending else { return }
            checkingReceipt = pending.requestID
            do {
                let receipt = try await dispatcher.checkReceipt(for: pending, timeout: .zero)
                accept(receipt, for: id, note: pending.note)
                if notice == pending.localizedDescription { flash(receipt.summary) }
            } catch is BoardPendingDispatch { continue }
            catch {
                pendingDispatches[id] = nil
                flash(error.localizedDescription, isError: true)
            }
        }
    }

    private func accept(_ receipt: BoardDispatchReceipt, for id: String, note: String) {
        pendingDispatches[id] = nil
        if let i = snapshot.entries.firstIndex(where: { $0.id == id }) {
            receipt.link(&snapshot.entries[i].pin, note: note)
        }
        clearDrafts(id)
    }

    private func deliver(_ pin: BoardPin, note: String,
                         using send: @escaping (BoardDispatcher) async throws -> BoardDispatchReceipt) {
        guard !sending, current?.id == pin.id else { return }
        guard let dispatcher else { flash("样本不会发出任务"); return }
        let next = successor(of: pin)
        sending = true
        Task {
            defer { sending = false }
            do {
                let receipt = try await send(dispatcher)
                accept(receipt, for: pin.id, note: note)
                advance(to: next)
                flash(receipt.summary)
                reload()
            } catch let pending as BoardPendingDispatch {
                pendingDispatches[pin.id] = pending
                editor = nil
                flash(pending.localizedDescription, isError: !pending.queued)
            } catch {
                if pendingDispatches[pin.id]?.queued != true {
                    pendingDispatches[pin.id] = nil
                    if !note.isEmpty { editor = .note }
                }
                flash(error.localizedDescription, isError: true)
            }
        }
    }

    func abandon(_ pin: BoardPin) {
        guard !sending, let pending = pendingDispatches[pin.id],
              checkingReceipt != pending.requestID, let dispatcher else { return }
        do {
            try dispatcher.abandon(pending)
            pendingDispatches[pin.id] = nil
            if !pending.note.isEmpty { editor = .note }
            flash("已放弃等待。原消息可能已送达，请先核对对话。")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    private func clearDrafts(_ id: String) {
        notes[id] = nil
        reasons[id] = nil
        routes[id] = nil
        deferred.removeAll { $0 == id }
    }

    private func update(_ id: String, _ change: (inout BoardPin) -> Void) throws {
        let saved = try ledger?.update(id, mutate: change)
        guard let i = snapshot.entries.firstIndex(where: { $0.id == id }) else { return }
        if let saved { snapshot.entries[i].pin = saved }
        else { change(&snapshot.entries[i].pin) }
    }

    private func decline(_ pin: BoardPin) {
        let next = successor(of: pin)
        let reason = (reasons[pin.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try update(pin.id) {
                $0.status = .declined
                $0.declinedReason = reason
            }
            clearDrafts(pin.id)
            advance(to: next)
            flash("已加入「已避坑」")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func restore(_ pin: BoardPin) {
        let today = snapshot.today
        do {
            try update(pin.id) { $0.status = .unread; $0.declinedReason = ""; $0.day = today }
            selectDay(today)
            openPin(pin.id)
            flash("已放回今日待审项")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func triggerCollect() {
        guard !collecting else { return }
        var windows = collectWindows
        let custom = customWindow.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { windows.append(custom) }
        guard !snapshot.configuredEnvironments.isEmpty else {
            flash("请先在监控配置中启用采集环境", isError: true)
            return
        }
        guard !collectEnvs.isEmpty, !windows.isEmpty else {
            flash("请至少选择一个环境和一个时段", isError: true)
            return
        }
        guard let dispatcher else { flash("样本不会发出任务"); return }
        let targets = collectEnvs
        collecting = true
        Task {
            defer { collecting = false }
            do {
                let receipt = try await dispatcher.dispatchCollectVerified(environments: targets, windows: windows)
                if tool == .collector { tool = nil }
                flash(receipt.summary)
                reload()
            } catch { flash(error.localizedDescription, isError: true) }
        }
    }
}
