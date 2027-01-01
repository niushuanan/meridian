import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    func showCandidates() {
        guard !locked, !routeBusy || target != nil, stage == .composing else { return }
        presetMenuOpen = false
        if candidates.isEmpty {
            snapshot = nil
            if selected == nil { refreshCandidates() }
            else { locate(prompt, prompt.isEmpty ? .snapshot : .request(nil)) }
            return
        }
        expanded.toggle()
        highlighted = expanded ? selected : nil
        if expanded { panel?.makeKey() }
        else { clearPreview() }
    }

    func togglePresets() {
        guard !locked, stage == .composing else { return }
        clearPreview()
        expanded = false
        highlighted = nil
        presetMenuOpen.toggle()
        if presetMenuOpen { panel?.makeKey() }
    }

    func selectPreset(_ id: String?) {
        guard !locked else { return }
        selectedPresetID = id
        presetPinned = true
        presetMenuOpen = false
        pose = .bubblePop(.prompt)
    }

    func editPresets() {
        presetMenuOpen = false
        if let workspace, !floating {
            workspace.navigate(.settings, id: "section:routing")
        } else if !NSWorkspace.shared.open(URL(string: "meridian://settings?section=routing")!) {
            presetIssue = "无法打开系统设置"
        }
    }

    func select(_ index: Int) {
        guard !locked, candidates.indices.contains(index) else { return }
        stopLocating()
        selected = index
        pinned = true
        retry = false
        issue = ""
        expanded = false
        presetMenuOpen = false
        highlighted = nil
        clearPreview()
        reconcilePreset()
        pose = .bubblePop(.route)
    }

    func shortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !fading else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if recorder.binding.matchesCapture(recorder.captureBinding, code: Int(event.keyCode),
                                           flags: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)), held: held) {
            if !event.isARepeat { attachWindow() }
            return true
        }
        let shortcuts = held ? flags.subtracting(.shift) : flags
        if shortcuts == .command, event.keyCode == 9 {
            if locked { return true }
            if attach(.general) { return true }
            if stage == .listening {
                guard let text = NSPasteboard.general.string(forType: .string) else { return false }
                prompt = appended(text)
                return true
            }
            if editor?.window?.firstResponder !== editor || editor == nil {
                guard let text = NSPasteboard.general.string(forType: .string) else { return false }
                manual()
                edited(appended(text))
                return true
            }
            return false
        }
        guard flags.subtracting(.shift).isEmpty,
              editor?.hasMarkedText() != true,
              (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        if !inputKeys.isEmpty && event.keyCode != 53 {
            inputKeys.append(event)
            return true
        }
        if event.keyCode == 53 {
            if presetMenuOpen { presetMenuOpen = false }
            else if expanded { expanded = false; highlighted = nil; clearPreview() }
            else if stage != .idle { dismiss() }
            else { return false }
            return true
        }
        if stage == .listening, event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 {
            stopListening()
            return true
        }
        if event.keyCode == 48, stage == .composing {
            showCandidates()
            return true
        }
        if presetMenuOpen {
            presetMenuOpen = false
            if event.keyCode == 36 || event.keyCode == 76 { return true }
        }
        if expanded {
            let current = highlighted ?? selected
            switch event.keyCode {
            case 125: focusCandidate(min((current ?? -1) + 1, candidates.count - 1))
            case 126: focusCandidate(max(0, (current ?? candidates.count) - 1))
            case 36, 76: if let current { select(current) }
            default:
                if let digit = Int(event.charactersIgnoringModifiers ?? "") { select(digit - 1) }
            }
            return true
        }
        if stage == .composing, event.keyCode == 36 || event.keyCode == 76 {
            if flags.contains(.shift) { return false }
            if !event.isARepeat { send() }
            return true
        }
        if stage == .idle || stage == .listening || (stage == .composing && !editing && !locked) {
            guard let text = event.characters, text.rangeOfCharacter(from: .controlCharacters) == nil,
                  !text.isEmpty, !event.modifierFlags.contains(.function),
                  stage != .idle || !text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            inputKeys.append(event)
            manual()
            return true
        }
        return false
    }

    func checkConversation(_ source: WorkSource) {
        guard profile != nil else { return }
        Task {
            do {
                let actions = workspace?.delivery.actions ?? ConversationActions()
                let result = try await actions.open(source)
                if result == .needsAccessibility || result == .copied { issue = "已复制会话信息，请在目标应用里核对。" }
            } catch { issue = error.localizedDescription }
        }
    }

    func send() {
        guard canSend, let target, !expanded, !presetMenuOpen, editor?.hasMarkedText() != true else { return }
        guard let dispatcher else { issue = "预览中不会发送。"; return }
        if !floating { flight.previousCount = flight.activeCount() }
        sending = true
        issue = ""
        retry = false
        let chosenPreset = activePreset
        shipment = Task {
            do {
                let receipt = try await dispatcher.send(target, prompt: prompt, attachments: attachments,
                                                        title: title, mode: mode, preset: chosenPreset, pending: pending,
                                                        feedback: RouterFeedback(plan: plan, spoken: spoken))
                guard !Task.isCancelled else { return }
                delivered(receipt)
            } catch {
                guard !Task.isCancelled else { return }
                flight.previousCount = nil
                sending = false
                pending = error as? DeliveryPending
                issue = error.localizedDescription
                retry = pending == nil
                pose = .readyToConfirm
            }
        }
    }

    func delivered(_ receipt: DispatchReceipt) {
        sending = false
        pending = nil
        stage = .dispatched
        panel?.pause()
        panel?.ignoresMouseEvents = true
        pose = .dispatching
        flight.launch(receipt, hud: panel) { [weak self] in
            guard let self else { return }
            if floating { dismiss() } else { reset() }
        }
    }
}
