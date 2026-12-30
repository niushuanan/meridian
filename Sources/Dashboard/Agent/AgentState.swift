import AppKit
import Instrument
import Observation
import WorkbenchCore

@MainActor @Observable final class AgentState {
    enum Stage { case idle, listening, composing, dispatched }
    let profile: URL?
    let router: QuickRouter?
    let dispatcher: RouterDispatcher?
    let store: RouterAttachmentStore?
    let presetStore: RouterPresetStore
    let recorder: WakeRecorder
    let voice = VoiceController()
    let flight = AgentFlight()
    @ObservationIgnored var panel: AgentHudPanel?
    @ObservationIgnored var idle: () -> Void = {}
    @ObservationIgnored var snapshot: Task<ContextSnapshot, Never>?
    @ObservationIgnored var capture: Task<Void, Never>?
    var locating: Task<Void, Never>?
    @ObservationIgnored var polishing: Task<Void, Never>?
    @ObservationIgnored var shipment: Task<Void, Never>?
    @ObservationIgnored var closing: Task<Void, Never>?
    @ObservationIgnored var importing: Task<Void, Never>?
    @ObservationIgnored var fileBatches = [(urls: [URL], image: Data?, convert: Bool)]()
    @ObservationIgnored weak var editor: PromptText?
    @ObservationIgnored var inputKeys = [NSEvent]()
    @ObservationIgnored var held = false
    @ObservationIgnored var pinned = false
    @ObservationIgnored var presetPinned = false
    @ObservationIgnored var title = ""
    @ObservationIgnored var mode = "execute"

    var stage = Stage.idle
    var floating = false
    var pose = SpritePhase.idle
    var dragPoint: CGPoint?
    var dragging: Bool { dragPoint != nil }
    var rms = 0.0
    var preview = ""
    var prompt = ""
    var attachments = [RouterAttachment]()
    var candidates = [RouterCandidate]()
    var presets = [RouterPreset]()
    var selectedPresetID: String?
    var presetMenuOpen = false
    var presetIssue = ""
    var selected = 0
    var highlighted: Int?
    var expanded = false
    var editing = false
    var focusRequested = false
    var routeBusy = false
    var promptBusy = false
    var streaming = false
    var awaitingText: Bool { promptBusy && !streaming }
    var savingFiles = false
    var sending = false
    var pending: DeliveryPending?
    var issue = ""
    var needsMicrophone = false
    var retry = false
    var fading = false
    var poster: Double?
    var target: RouterCandidate? { candidates.indices.contains(selected) ? candidates[selected] : nil }
    var availablePresets: [RouterPreset] {
        presets.filter { $0.matches(target) || (locating != nil && $0.id == selectedPresetID) }
    }
    var activePreset: RouterPreset? {
        guard let selectedPresetID else { return nil }
        return presets.first { $0.id == selectedPresetID }
    }
    var locked: Bool { sending || pending != nil || stage == .dispatched }
    var canSend: Bool {
        stage == .composing && !sending && pending?.canCheck != false && !promptBusy && !routeBusy &&
            locating == nil && !savingFiles && target != nil &&
            !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(profile: URL?, root: URL?, client: HarnessBridge?, preferences: UserDefaults?) {
        self.profile = profile
        router = client.map { QuickRouter(bridge: $0) }
        store = root.map { RouterAttachmentStore(root: $0) }
        presetStore = RouterPresetStore(root: root)
        if let root, let profile { dispatcher = RouterDispatcher(profile: profile, root: root) }
        else { dispatcher = nil }
        recorder = WakeRecorder(preferences)
        reloadPresets()
    }

    func handle(_ command: Message.Action, onPage: Bool) {
        switch command {
        case .voicePrepare:
            if profile != nil, stage != .listening { voice.warmUp() }
        case .voiceToggle, .voiceStart:
            guard !locked, !fading, !promptBusy, !routeBusy else { return }
            if stage == .listening {
                if command == .voiceToggle { stopListening() }
                return
            }
            let showPanel = !floating && (stage == .idle || !onPage)
            if showPanel { floating = true }
            held = command == .voiceStart
            listen()
            if showPanel { showHud() }
        case .voiceStop:
            if stage == .listening { stopListening() }
        case .voiceCancel:
            if held { interrupt() }
        default: break
        }
    }

    private func showHud(paused: Bool = false) {
        panel = AgentHudPanel(self)
        if paused { panel?.pause() }
        panel?.show()
    }

    func detachWindow() {
        recorder.cancel()
        guard !floating, sending || pending != nil else { return }
        floating = true
        showHud(paused: true)
    }

    func listen() {
        guard !locked, !fading else { return }
        if stage == .listening { stopListening(); return }
        guard !promptBusy, !routeBusy else { return }
        stopLocating()
        snapshot = nil
        flight.clear()
        expanded = false
        presetMenuOpen = false
        reloadPresets()
        issue = ""
        retry = false
        needsMicrophone = false
        preview = ""
        stage = .listening
        pose = .waking
        guard profile != nil else { return }
        let job = beginSnapshot()
        let terms = Task { await job.value.contextualStrings }
        let opening = voice.start(contextualStrings: terms, onSpeech: { [router] in await router?.prepare() }) { [weak self] text in
            self?.preview = text
        } onLevel: { [weak self] level in self?.rms = level }
        capture = Task {
            do { try await opening.value }
            catch { if !Task.isCancelled { voiceIssue(error) } }
        }
    }

    func stopListening() {
        guard stage == .listening else { return }
        held = false
        pose = .thinking
        stage = .composing
        routeBusy = !pinned
        promptBusy = true
        let started = capture
        capture = Task {
            await started?.value
            guard !Task.isCancelled else { return }
            do {
                let draft = try await voice.stop()
                guard !Task.isCancelled else { return }
                rms = 0
                if let draft { process(draft) }
                else if !prompt.isEmpty || !attachments.isEmpty { manual() }
                else { dismiss() }
            } catch {
                if !Task.isCancelled { voiceIssue(error) }
            }
        }
    }

    private func voiceIssue(_ error: Error) {
        manual()
        if case VoiceError.microphone = error { needsMicrophone = true }
        issue = error.localizedDescription
    }

    func interrupt() {
        held = false
        preview = ""
        if !prompt.isEmpty || !attachments.isEmpty { manual(focus: false) }
        else { dismiss() }
    }

    func manual(focus: Bool = true) {
        guard !locked else { return }
        flight.clear()
        if stage == .idle { reloadPresets() }
        if stage == .listening || promptBusy {
            capture?.cancel()
            voice.cancel()
            if !streaming && !preview.isEmpty { edited(appended(preview)) }
            preview = ""
            stopPolishing()
            rms = 0
        }
        stage = .composing
        pose = .readyToConfirm
        focusRequested = focus && panel?.acceptsKeys != false
        if focusRequested { panel?.makeKey() }
        if candidates.isEmpty && locating == nil { locate(prompt, .snapshot) }
        else if locating == nil { routeBusy = false }
    }

    func appended(_ text: String) -> String {
        prompt.isEmpty ? text : prompt + "\n" + text
    }

    func process(_ draft: VoiceDraft) {
        preview = draft.text
        let prefix = appended("")
        clearSuggestion()
        if !pinned { locate(prefix + draft.text, .request(draft.wav)) }
        polishing = Task {
            let result = await router?.polish(draft.text, wav: draft.wav) { [weak self] text in
                guard let self, polishing != nil, !Task.isCancelled else { return }
                if !streaming { pose = .bubblePop(.prompt) }
                streaming = true
                prompt = prefix + text
            } ?? draft.text
            guard !Task.isCancelled else { return }
            if result.isEmpty {
                issue = "没听清这段话，请再说一次或直接输入。"
                focusRequested = true
            } else { prompt = prefix + result }
            if !streaming { pose = .bubblePop(.prompt) }
            streaming = false
            promptBusy = false
            polishing = nil
        }
    }

    func stopPolishing() {
        polishing?.cancel()
        polishing = nil
        streaming = false
        promptBusy = false
    }

    func dismiss() {
        guard !sending, !fading else { return }
        cancelInput()
        expanded = false
        presetMenuOpen = false
        if stage != .dispatched { pose = .dismissing }
        else if flight.start != nil { flight.clear() }
        fading = true
        closing = Task {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            reset()
        }
    }

    func cancelInput() {
        held = false
        inputKeys.removeAll()
        capture?.cancel()
        voice.cancel()
        snapshot?.cancel()
        snapshot = nil
        stopLocating()
        stopPolishing()
        importing?.cancel()
        importing = nil
        fileBatches.removeAll()
    }

    func reset() {
        closing?.cancel()
        closing = nil
        if floating || flight.start != nil { flight.clear() }
        cancelInput()
        panel?.hide()
        panel = nil
        stage = .idle
        floating = false
        pose = .idle
        preview = ""
        prompt = ""
        issue = ""
        clearSuggestion()
        attachments = []
        candidates = []
        selectedPresetID = nil
        presetMenuOpen = false
        selected = 0
        highlighted = nil
        pending = nil
        rms = 0
        pinned = false
        presetPinned = false
        expanded = false
        editing = false
        dragPoint = nil
        focusRequested = false
        savingFiles = false
        routeBusy = false
        sending = false
        retry = false
        needsMicrophone = false
        fading = false
        idle()
    }

    func stop() {
        recorder.cancel()
        closing?.cancel()
        shipment?.cancel()
        flight.clear()
        reset()
    }
}
