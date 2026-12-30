import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    func beginSnapshot() -> Task<ContextSnapshot, Never> {
        if let snapshot { return snapshot }
        let clean = attachments.isEmpty && !savingFiles
        let job = Task { [profile, store] in
            guard let profile else { return ContextSnapshot(candidates: []) }
            if clean, let store { Task.detached(priority: .utility) { store.prune() } }
            return await ContextSnapshot.capture(profile: profile)
        }
        snapshot = job
        return job
    }

    enum RouteInput {
        case snapshot, edit, request(Data?)
    }

    func clearSuggestion() {
        title = ""
        mode = "execute"
        if !presetPinned { selectedPresetID = nil }
    }

    func reloadPresets() {
        do {
            presets = try presetStore.load()
            presetIssue = ""
        } catch {
            presets = []
            presetIssue = "无法读取预设，请检查 presets.json"
        }
        if locating == nil { reconcilePreset() }
    }

    func reconcilePreset() {
        if selectedPresetID != nil, activePreset?.matches(target) != true {
            selectedPresetID = nil
            presetPinned = false
        }
    }

    func edited(_ value: String) {
        guard !locked, prompt != value else { return }
        if streaming { stopPolishing() }
        prompt = value
        issue = ""
        retry = false
        needsMicrophone = false
        clearSuggestion()
        if !pinned { locate(value, .edit) }
    }

    func stopLocating() {
        locating?.cancel()
        locating = nil
        routeBusy = false
    }

    func locate(_ text: String, _ input: RouteInput) {
        stopLocating()
        let source = beginSnapshot()
        if case .request = input { routeBusy = true }
        locating = Task {
            defer {
                if !Task.isCancelled {
                    locating = nil
                    routeBusy = false
                }
            }
            let snapshot = await source.value
            guard !Task.isCancelled, !pinned else { return }
            let wav: Data?
            switch input {
            case .request(let audio): wav = audio
            case .snapshot, .edit:
                candidates = snapshot.fallback(for: text)
                selected = 0
                // A provisional folder must not discard a manual choice before the router replies.
                guard case .edit = input, router != nil,
                      text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6 else {
                    reconcilePreset()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !pinned, prompt == text else { return }
                routeBusy = !expanded
                wav = nil
            }
            guard let router else {
                candidates = snapshot.fallback(for: text)
                selected = 0
                reconcilePreset()
                return
            }
            let plan = await router.route(text, snapshot: snapshot, wav: wav, presets: presets)
            guard !Task.isCancelled, !pinned else { return }
            candidates = plan.candidates
            title = plan.title
            mode = plan.mode
            selected = 0
            if !presetPinned { selectedPresetID = plan.presetId }
            reconcilePreset()
            pose = .bubblePop(.route)
        }
    }
}
