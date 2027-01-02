import AppKit
import Instrument
import Observation
import WorkbenchCore

@MainActor @Observable final class AgentState {
    enum Stage { case idle, listening, composing, dispatched }
    let profile: URL?
    let router: QuickRouter?
    let routing: RouterScopeState
    let dispatcher: RouterDispatcher?
    let store: RouterAttachmentStore?
    @ObservationIgnored weak var workspace: Workspace? {
        didSet { if workspace != nil { stopObservingHudConfig() } }
    }
    @ObservationIgnored private var hudObserver: NSObjectProtocol?
    @ObservationIgnored var routingConfig = RoutingConfig()
    @ObservationIgnored var workspaces = [WorkspaceEntry]()
    @ObservationIgnored var projects = [ProjectRule]()
    @ObservationIgnored var routeCue = RouteCue()
    @ObservationIgnored var runtime = RuntimeConfig()
    let recorder: WakeRecorder
    let voice = VoiceController()
    let flight = AgentFlight()
    @ObservationIgnored var panel: AgentHudPanel?
    @ObservationIgnored var previewPanel: CandidatePreviewPanel?
    @ObservationIgnored var attachmentPanel: AttachmentPreviewPanel?
    @ObservationIgnored weak var candidateListView: NSView?
    @ObservationIgnored var hoveredCandidate: Int?
    @ObservationIgnored var previewTask: Task<Void, Never>?
    @ObservationIgnored var previewLoadingTask: Task<Void, Never>?
    @ObservationIgnored var previewShowTask: Task<Void, Never>?
    @ObservationIgnored var previewHideTask: Task<Void, Never>?
    @ObservationIgnored var previewGeneration = 0
    @ObservationIgnored var idle: () -> Void = {}
    @ObservationIgnored var snapshot: Task<ContextSnapshot, Never>?
    @ObservationIgnored var capture: Task<Void, Never>?
    var locating: Task<Void, Never>?
    @ObservationIgnored var polishing: Task<Void, Never>?
    @ObservationIgnored var shipment: Task<Void, Never>?
    @ObservationIgnored var closing: Task<Void, Never>?
    var windowCapture: Task<Void, Never>?
    var importing: Task<Void, Never>?
    @ObservationIgnored var fileBatches = [(urls: [URL], image: Data?, convert: Bool)]()
    @ObservationIgnored weak var editor: PromptText?
    @ObservationIgnored var inputKeys = [NSEvent]()
    @ObservationIgnored var held = false
    @ObservationIgnored var pinned = false
    @ObservationIgnored var plan: RoutePlan?
    @ObservationIgnored var spoken = ""
    @ObservationIgnored var presetPinned = false
    @ObservationIgnored var title = ""
    @ObservationIgnored var mode = "execute"

    var stage = Stage.idle
    var floating = false
    var pose = SpritePhase.idle
    var dragPoint: CGPoint?
    var dragging: Bool { dragPoint != nil }
    var rms = 0.0
    var recordingSeconds = 0.0
    var prompt = ""
    var attachments = [RouterAttachment]()
    var previewAttachmentID: String?
    var candidates = [RouterCandidate]()
    var presets = [RouterPreset]()
    var selectedPresetID: String?
    var presetMenuOpen = false
    var presetIssue = ""
    // A missing pinned conversation leaves no default until the user picks a replacement.
    var selected: Int? = 0
    var highlighted: Int?
    var previewIndex: Int?
    var previewLoading = false
    var turnPreviews = [String: ConversationTurnPreview]()
    var expanded = false {
        didSet { if oldValue && !expanded { clearPreview() } }
    }
    var editing = false
    var focusRequested = false
    var routeBusy = false
    var promptBusy = false
    var streaming = false
    var awaitingText: Bool { promptBusy && !streaming }
    var savingFiles: Bool { importing != nil || windowCapture != nil }
    var sending = false
    var pending: DeliveryPending?
    var issue = ""
    var needsMicrophone = false
    var retry = false
    var fading = false
    var poster: Double?
    var target: RouterCandidate? {
        guard let selected, candidates.indices.contains(selected) else { return nil }
        return candidates[selected]
    }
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
        routing = RouterScopeState(profile: profile, bridge: client)
        router = client.map { QuickRouter(bridge: $0) }
        store = root.map { RouterAttachmentStore(root: $0) }
        if let root, let profile { dispatcher = RouterDispatcher(profile: profile, root: root) }
        else { dispatcher = nil }
        recorder = WakeRecorder(preferences)
        routing.onChange = { [weak self] in self?.scopeChanged() }
        flight.routing = routing
        if let root { configure(ConfigFile(root: root).value) }
    }

    func handle(_ command: Message.Action, onPage: Bool) {
        switch command {
        case .voicePrepare:
            if profile != nil, stage == .idle {
                snapshot = nil
                _ = beginSnapshot()
            }
        case .voiceToggle, .voiceStart:
            routing.close()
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

    func showHud(paused: Bool = false) {
        // A global wake can start the HUD without ever mounting the assistant page.
        if let profile, workspace == nil, hudObserver == nil {
            let file = ConfigFile(profile: profile)
            configure(file.value)
            hudObserver = file.observe { [weak self] in self?.configure(file.value) }
        }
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

    func manual(focus: Bool = true, preferred: RouterCandidate? = nil) {
        guard !locked else { return }
        flight.clear()
        if stage == .listening || promptBusy {
            capture?.cancel()
            voice.cancel()
            if !pinned { stopLocating() }
            stopPolishing()
            rms = 0
        }
        stage = .composing
        pose = .readyToConfirm
        focusRequested = focus && panel?.acceptsKeys != false
        if focusRequested { panel?.makeKey() }
        if let preferred {
            // Keep the clicked conversation selected even if typing starts before the new snapshot arrives.
            candidates = [preferred]
            selected = 0
            pinned = true
            refreshCandidates()
        } else if candidates.isEmpty && locating == nil { locate(prompt, .snapshot) }
        else if locating == nil { routeBusy = false }
    }

    func appended(_ text: String) -> String {
        prompt.isEmpty ? text : prompt + "\n" + text
    }

    func dismiss() {
        guard !sending, !fading else { return }
        cancelInput()
        closeAttachmentPreview()
        clearPreview()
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
        windowCapture?.cancel()
        windowCapture = nil
        importing?.cancel()
        importing = nil
        fileBatches.removeAll()
    }

    private func stopObservingHudConfig() {
        if let hudObserver {
            DistributedNotificationCenter.default().removeObserver(hudObserver)
            self.hudObserver = nil
        }
    }

    func reset() {
        closing?.cancel()
        closing = nil
        if floating || flight.start != nil { flight.clear() }
        cancelInput()
        stopObservingHudConfig()
        closeAttachmentPreview()
        clearPreview()
        panel?.hide()
        panel = nil
        stage = .idle
        floating = false
        pose = .idle
        recordingSeconds = 0
        prompt = ""
        issue = ""
        clearSuggestion()
        spoken = ""
        plan = nil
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
        routeBusy = false
        sending = false
        retry = false
        needsMicrophone = false
        fading = false
        idle()
    }

    func stop() {
        routing.stop()
        recorder.cancel()
        closing?.cancel()
        shipment?.cancel()
        flight.clear()
        reset()
    }
}
