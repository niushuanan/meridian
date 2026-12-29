import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    func showCandidates() {
        guard !locked, !routeBusy, stage == .composing else { return }
        if candidates.isEmpty {
            snapshot = nil
            locate(prompt, local: prompt.isEmpty)
            return
        }
        expanded.toggle()
        highlighted = expanded ? selected : nil
        if expanded { panel?.makeKey() }
    }

    func select(_ index: Int) {
        guard !locked, candidates.indices.contains(index) else { return }
        selected = index
        pinned = true
        retry = false
        issue = ""
        expanded = false
        highlighted = nil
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
              (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        if event.keyCode == 53 {
            if expanded { expanded = false; highlighted = nil }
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
        if stage == .listening || (stage == .composing && !editing && !locked) {
            guard let text = event.characters, text.rangeOfCharacter(from: .controlCharacters) == nil,
                  !text.isEmpty, !event.modifierFlags.contains(.function) else { return false }
            manual()
            if let editor {
                editor.window?.makeFirstResponder(editor)
                editor.keyDown(with: event)
            } else { edited(prompt + text) }
            return true
        }
        return false
    }

    func edited(_ value: String) {
        if streaming { stopPolishing() }
        prompt = value
        issue = ""
        retry = false
        needsMicrophone = false
        if !pinned, let snapshot, !routeBusy, title.isEmpty {
            locating?.cancel()
            locating = Task {
                let source = await snapshot.value
                guard !Task.isCancelled else { return }
                candidates = source.fallback(for: value)
                selected = 0
                locating = nil
            }
        }
    }

    func send() {
        guard canSend, let target, !expanded, editor?.hasMarkedText() != true else { return }
        guard let dispatcher else { issue = "预览中不会发送。"; return }
        if !floating { flight.previousCount = flight.activeCount() }
        sending = true
        issue = ""
        retry = false
        shipment = Task {
            do {
                let receipt = try await dispatcher.send(target, prompt: prompt, attachments: attachments,
                                                        title: title, mode: mode, pending: pending)
                guard !Task.isCancelled else { return }
                delivered(receipt)
            } catch {
                guard !Task.isCancelled else { return }
                flight.previousCount = nil
                sending = false
                pending = (error as? RouterDispatcher.Pending)?.request
                issue = error.localizedDescription
                retry = true
                pose = .readyToConfirm
            }
        }
    }

    func delivered(_ receipt: DispatchReceipt) {
        sending = false
        pending = nil
        stage = .dispatched
        pose = .dispatching
        let delay = flight.launch(receipt, floating: floating)
        closing = Task {
            do { try await Task.sleep(for: delay) } catch { return }
            if floating { dismiss() } else { reset() }
        }
    }
}
