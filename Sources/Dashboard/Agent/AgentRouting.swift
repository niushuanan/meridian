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
        clearPreview()
        expanded = false
        let current = target
        candidates.removeAll { !routing.overview.scope.allows($0.client, $0.folderPath) }
        if selected == nil {
            if stage == .composing { refreshCandidates() }
            return
        }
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
        // Freeze the foreground before showing the panel. Resolve its name off the hotkey path.
        let foreground = NSWorkspace.shared.frontmostApplication
        let page = workspace?.page.title ?? ""
        let visible = workspace?.delivery.windowVisible == true
        let clean = attachments.isEmpty && !savingFiles
        let job = Task { [weak self, profile, store, routing] in
            guard let profile, !Task.isCancelled else { return ContextSnapshot(candidates: []) }
            self?.routeCue = RouteCue(page: page, windowVisible: visible, foregroundPID: foreground?.processIdentifier,
                                      frontmostApp: foreground?.localizedName ?? "")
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

    func configure(_ config: WorkbenchConfig) {
        let agents = config.routeAgents
        let old = routing.agents
        let refreshScope = old.map(\.id) != agents.map(\.id) || old.map(\.adapter) != agents.map(\.adapter)
            || workspaces != config.workspaces || routingConfig.contextSources != config.routing.contextSources
        let reroute = refreshScope || projects != config.projects || routingConfig.defaultAgentID != config.routing.defaultAgentID ||
            runtime.provider(for: .route) != config.runtime.provider(for: .route)
        workspaces = config.workspaces
        projects = config.projects
        routingConfig = config.routing
        runtime = config.runtime
        routing.configure(config, refresh: refreshScope)
        if presets != config.routing.presets {
            presets = config.routing.presets
            reconcilePreset()
        }
        guard reroute else { return }
        snapshot?.cancel()
        snapshot = nil
        guard !locked else { return }
        stopLocating()
        plan = nil
        let previous = target
        candidates.removeAll { row in !agents.contains { $0.client == row.client } }
        selected = previous.flatMap { candidates.firstIndex(of: $0) } ?? (pinned ? nil : 0)
        highlighted = nil
        clearPreview()
        if candidates.isEmpty { expanded = false }
        reconcilePreset()
        guard stage == .composing, profile != nil else { return }
        refreshCandidates()
    }

    func refreshCandidates() {
        let request = beginSnapshot()
        locating = Task {
            let refreshed = await request.value
            guard !Task.isCancelled else { return }
            locating = nil
            let prior = target
            let kept = refreshed.candidates.first {
                $0.client == prior?.client && $0.folderPath == prior?.folderPath && $0.conversationId == prior?.conversationId
            }
            var matches = refreshed.fallback(for: prompt)
            if pinned, let kept {
                matches.removeAll { $0 == kept }
                matches.insert(kept, at: 0)
            }
            clearPreview()
            candidates = matches
            selected = pinned && kept == nil ? nil : 0
            if selected == nil {
                highlighted = nil
                expanded = !matches.isEmpty
            }
            reconcilePreset()
            if !pinned, !prompt.isEmpty { locate(prompt, .edit) }
        }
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
                    clearPreview()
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
                clearPreview()
                candidates = snapshot.fallback(for: text)
                selected = 0
                reconcilePreset()
                return
            }
            let plan = await router.route(text, snapshot: snapshot, audio: audio, presets: presets, cue: routeCue) { [weak self] reason in
                if case .request(nil) = input, !Task.isCancelled { self?.issue = "路由失败，请手动选择目标。\(reason)" }
            }
            guard !Task.isCancelled, !pinned else { return }
            if case .edit = input, expanded { return }
            guard audio != nil else { suggest(plan); return }
            if plan.matched { suggest(plan) }
            await polishing?.value
            guard !Task.isCancelled, !pinned, !expanded else { return }
            let reviewed = await router.review(plan, transcript: prompt, snapshot: snapshot)
            guard !Task.isCancelled, !pinned, !expanded else { return }
            if plan.matched && reviewed.candidates == plan.candidates { self.plan = reviewed }
            else { suggest(reviewed) }
        }
    }

    private func suggest(_ plan: RoutePlan) {
        self.plan = plan
        let changed = target != plan.candidates.first
        clearPreview()
        candidates = plan.candidates
        title = plan.title
        mode = plan.mode
        selected = 0
        if !presetPinned { selectedPresetID = plan.presetId }
        reconcilePreset()
        if changed { pose = .bubblePop(.route) }
    }
}
