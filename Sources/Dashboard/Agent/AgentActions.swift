import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    func showCandidates() {
        guard !locked, !routeBusy, stage == .composing else { return }
        presetMenuOpen = false
        if candidates.isEmpty {
            snapshot = nil
            locate(prompt, prompt.isEmpty ? .snapshot : .request(nil))
            return
        }
        expanded.toggle()
        highlighted = expanded ? selected : nil
        if expanded { panel?.makeKey() }
    }

    func togglePresets() {
        guard !locked, stage == .composing else { return }
        expanded = false
        highlighted = nil
        if !presetMenuOpen { reloadPresets() }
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

    func openPresetsFile() {
        guard let file = presetStore.file else { return }
        presetMenuOpen = false
        if !NSWorkspace.shared.open(file) { presetIssue = "无法打开 presets.json" }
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
        reconcilePreset()
        pose = .bubblePop(.route)
    }

    func shortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !fading else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, event.charactersIgnoringModifiers == "v" {
            if locked { return true }
            if attach(.general) { return true }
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
            else if expanded { expanded = false; highlighted = nil }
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
            case 125: highlighted = min(current + 1, candidates.count - 1)
            case 126: highlighted = max(0, current - 1)
            case 36, 76: select(current)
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
                                                        title: title, mode: mode, preset: chosenPreset, pending: pending)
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
        let showReceipt = floating && (receipt.queued || receipt.taskID.isEmpty)
        pose = showReceipt ? .bubblePop(.prompt) : .dispatching
        let delay = flight.launch(receipt, floating: floating)
        closing = Task {
            do {
                if showReceipt {
                    try await Task.sleep(for: .milliseconds(2900))
                    pose = .dispatching
                }
                try await Task.sleep(for: delay)
            } catch { return }
            if floating { dismiss() } else { reset() }
        }
    }
}
