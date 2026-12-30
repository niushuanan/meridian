import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    func scopeChanged() {
        snapshot?.cancel()
        snapshot = nil
        guard !locked else { return }
        stopLocating()
        plan = nil
        expanded = false
        let current = target
        candidates.removeAll { !routing.overview.scope.allows($0.client, $0.folderPath) }
        selected = current.flatMap { candidates.firstIndex(of: $0) } ?? 0
        if current != target {
            pinned = false
            clearSuggestion()
            reconcilePreset()
        }
        if stage == .composing, !pinned { locate(prompt, prompt.isEmpty ? .snapshot : .edit) }
    }

    func beginSnapshot() -> Task<ContextSnapshot, Never> {
        if let snapshot { return snapshot }
        let clean = attachments.isEmpty && !savingFiles
        let job = Task { [profile, store, routing] in
            guard let profile else { return ContextSnapshot(candidates: []) }
            if clean, let store { Task.detached(priority: .utility) { store.prune() } }
            let result = await ContextSnapshot.capture(profile: profile)
            if !Task.isCancelled, !routing.presented { routing.overview.scope = result.scope }
            return result
        }
        snapshot = job
        return job
    }

    enum RouteInput {
        case snapshot, edit, request(VoiceAudio?)
    }

    func clearSuggestion() {
        title = ""
        mode = "execute"
        if !presetPinned { selectedPresetID = nil }
    }

    func reloadPresets() {
        let loaded: [RouterPreset]
        let issue: String
        do {
            loaded = try presetStore.load()
            issue = ""
        } catch {
            loaded = []
            issue = "无法读取预设，请检查 presets.json"
        }
        if presets != loaded { presets = loaded }
        if presetIssue != issue { presetIssue = issue }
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
            let audio: VoiceAudio?
            switch input {
            case .request(let clip): audio = clip
            case .snapshot, .edit:
                if target == nil {
                    candidates = snapshot.fallback(for: text)
                    selected = 0
                }
                guard case .edit = input, router != nil,
                      text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6 else {
                    reconcilePreset()
                    return
                }
                routeBusy = !expanded
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !pinned, prompt == text else { return }
                audio = nil
            }
            guard let router else {
                candidates = snapshot.fallback(for: text)
                selected = 0
                reconcilePreset()
                return
            }
            let plan = await router.route(text, snapshot: snapshot, audio: audio, presets: presets)
            guard !Task.isCancelled, !pinned else { return }
            if case .edit = input, expanded { return }
            guard audio != nil else { suggest(plan); return }
            if plan.matched { suggest(plan) }
            await polishing?.value
            guard !Task.isCancelled, !pinned, !expanded else { return }
            let reviewed = await router.review(plan, transcript: prompt, snapshot: snapshot)
            guard !Task.isCancelled, !pinned, !expanded else { return }
            if plan.matched { self.plan = reviewed }
            else { suggest(reviewed) }
        }
    }

    private func suggest(_ plan: RoutePlan) {
        self.plan = plan
        let changed = target != plan.candidates.first
        candidates = plan.candidates
        title = plan.title
        mode = plan.mode
        selected = 0
        if !presetPinned { selectedPresetID = plan.presetId }
        reconcilePreset()
        if changed { pose = .bubblePop(.route) }
    }
}
