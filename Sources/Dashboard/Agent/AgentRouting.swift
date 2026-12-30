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
        case snapshot, edit, request(VoiceAudio?)
    }

    func clearSuggestion() {
        title = ""
        mode = "execute"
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
                      text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6 else { return }
                routeBusy = !expanded
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !pinned, prompt == text else { return }
                audio = nil
            }
            guard let router else {
                candidates = snapshot.fallback(for: text)
                selected = 0
                return
            }
            let plan = await router.route(text, snapshot: snapshot, audio: audio)
            guard !Task.isCancelled, !pinned else { return }
            if case .edit = input, target != nil && (!plan.matched || expanded) { return }
            self.plan = plan
            let changed = target != plan.candidates.first
            candidates = plan.candidates
            title = plan.title
            mode = plan.mode
            selected = 0
            if changed { pose = .bubblePop(.route) }
        }
    }
}
