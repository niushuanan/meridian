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

    var inputBlocked: Bool { workspace?.tourActive == true || tool != nil || production != nil || preview != nil || editingNote || ignored?.reason != nil || sending }

    func escape() -> Bool {
        if production != nil { production = nil }
        else if preview != nil { preview = nil }
        else if tool != nil { tool = nil }
        else if ignored?.reason != nil { offerUndo() }
        else if editingNote { editingNote = false }
        else if dossierOpen { dossierOpen = false }
        else { return false }
        return true
    }

    func step(_ delta: Int) {
        guard !inputBlocked, mode == .review, layout == .carousel else { return }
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
        editingNote = false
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
        if current?.recovery != nil { return }
        if let pending = pendingDispatches[pin.id] {
            guard checkingReceipt != pending.requestID else { return }
            deliver(pin, note: pending.note) { try await $0.checkReceipt(for: pending) }
            return
        }
        let note = editingNote ? (notes[pin.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if editingNote && note.isEmpty { return }
        let request = Request(pin: pin, route: route(for: pin), note: note)
        if pin.prodAction.isEmpty { execute(request, codeOnly: true) }
        else { production = request }
    }

    func resume(_ pin: BoardPin, check: BoardRecovery.Check? = nil) {
        guard !sending, let dispatcher, current?.id == pin.id else { return }
        sending = true
        Task {
            defer { sending = false; reload() }
            do {
                let receipt = try await dispatcher.dispatchExecuteVerified(pin: pin, check: check)
                flash(receipt.summary)
            } catch is BoardRecovery {
                flash("还有派发待核实，请查看对应的原对话。")
            } catch { flash(error.localizedDescription, isError: true) }
        }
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
                editingNote = false
                flash(pending.localizedDescription, isError: !pending.queued)
            } catch {
                if pendingDispatches[pin.id]?.queued != true {
                    pendingDispatches[pin.id] = nil
                    if !note.isEmpty { editingNote = true }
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
            if !pending.note.isEmpty { editingNote = true }
            flash("已放弃等待。原消息可能已送达，请先核对对话。")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    private func clearDrafts(_ id: String) {
        notes[id] = nil
        routes[id] = nil
        deferred.removeAll { $0 == id }
    }

    func changePin(_ id: String, _ change: (inout BoardPin) throws -> Void) throws {
        let saved = try ledger?.update(id, mutate: change)
        guard let i = snapshot.entries.firstIndex(where: { $0.id == id }) else { return }
        if let saved { snapshot.entries[i].pin = saved }
        else { try change(&snapshot.entries[i].pin) }
    }

    func ignore(_ pin: BoardPin) {
        guard !inputBlocked, pendingDispatches[pin.id] == nil else { return }
        let next = successor(of: pin)
        do {
            try changePin(pin.id) {
                guard $0.status == .unread && !$0.awaitingReceipt else { throw Problem("这条发现已交给 Agent 处理。") }
                $0.status = .declined
                $0.declinedReason = ""
            }
            finishIgnore()
            if layout == .carousel { advance(to: next) }
            else if selection == pin.id { selection = nil }
            notice = ""
            ignored = Ignored(id: pin.id, title: pin.title)
            offerUndo()
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func offerUndo() {
        ignored?.reason = nil
        undoTimer?.cancel()
        undoTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            if self?.ignored?.reason == nil { self?.finishIgnore() }
        }
    }

    func finishIgnore() {
        undoTimer?.cancel()
        if let ignored { clearDrafts(ignored.id) }
        ignored = nil
    }

    func triggerCollect() {
        guard !collecting else { return }
        var windows = collectWindows
        if let customWindow {
            guard let label = customWindow.label else { flash("请选择有效的起止时间", isError: true); return }
            windows.append(label)
        }
        guard !snapshot.configuredEnvironments.isEmpty else {
            flash("请先启用监控环境", isError: true)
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
