import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

@Observable @MainActor final class TourShowcase {
    static let now = Scenes.now
    let model: Workspace
    let tasks: FactorySnapshot
    private let opening: FactorySnapshot
    private let sent: FactorySnapshot
    private(set) var target = TourTarget.agent
    private(set) var director = TourDirector(.agent)
    private(set) var elapsed = 0.0
    private(set) var index = 0
    private(set) var paused = false
    private(set) var reduced = false
    var cues = [TourCue: CGRect]()
    private(set) var chartHover: Int?
    private(set) var lastClick: CGRect?
    @ObservationIgnored private var started = ProcessInfo.processInfo.systemUptime
    var playing: Bool { !paused && !reduced }
    var beat: TourBeat { director.beats[index] }
    var showingProof: Bool { beat.event == .enlarge }
    var engine: String { target == .settings && index > 0 ? "dsh" : "antigravity" }
    var expanded: Bool { beat.event == .advanced }

    init(for original: WorkbenchConfig) throws {
        model = Workspace(profile: nil, root: nil, now: Self.now, preferences: nil,
                          actions: Scenes.inertConversations, autoOnboarding: false)
        var config = Scenes.legacyConfig
        config.workflow = WorkflowConfig()
        config.agentDisplayName = original.agentDisplayName
        config.sidebar = original.sidebar
        config.home = config.sidebar.first ?? "settings"
        guard model.config.save({ $0 = config }) else { throw Problem(model.config.error) }
        tasks = try Self.tasks(config)
        let prior = tasks.tasks.filter { $0.id != "polling" }
        opening = FactorySnapshot(prior.filter { $0.id != "work-0" }.map(\.events), rules: config.projects)
        sent = FactorySnapshot(prior.map(\.events), rules: config.projects)
        model.board.snapshot = BoardSample.snapshot(now: Self.now, latest: sent.feed)
        model.board.selectedDay = model.board.snapshot.today
        model.agent.routing.overview = Scenes.sampleScope()
        model.token.unit = .chinese
        model.token.range = 3
        model.token.install(TourLedger.sample())
        model.delivery.installed = model.delivery.skillAgents.map(\.client)
        model.setWindowVisible(true)
    }

    func start(_ scene: TourTarget) {
        model.agent.stage = .idle
        model.agent.flight.clear()
        model.agent.routing.presented = false
        model.delivery.selected = nil
        model.delivery.layout = 0
        model.delivery.data = scene == .agent ? opening : scene == .board ? sent : tasks
        chartHover = nil
        target = scene
        index = 0
        lastClick = nil
        director = TourDirector(scene)
        elapsed = 0
        paused = false
        switch scene {
        case .agent:
            let agent = model.agent
            agent.poster = reduced ? 0.4 : nil
            agent.pose = .idle
            agent.prompt = ""
            agent.candidates = []
            agent.streaming = false
            agent.rms = 0
        case .token:
            model.token.range = 3
            model.token.detailTab = 0
        case .board:
            let state = model.board
            state.snapshot = BoardSample.snapshot(now: Self.now, latest: sent.feed)
            state.selectedDay = state.snapshot.today
            state.schedule = BoardSample.schedule
            state.openPin("covers")
        case .pipeline:
            model.delivery.stageFocusID = "review"
        case .settings:
            model.settingsSection = 1
        }
        model.activatePage(scene.page)
        started = ProcessInfo.processInfo.systemUptime
        if reduced { advance(to: director.still) }
    }

    func setReduced(_ value: Bool) {
        guard reduced != value else { return }
        reduced = value
        start(target)
    }

    func togglePause() {
        guard !reduced else { return }
        paused.toggle()
        if !paused { started = ProcessInfo.processInfo.systemUptime - elapsed }
    }

    func play(in tour: TourState) async {
        while !Task.isCancelled, playing, tour.showcase === self {
            let time = ProcessInfo.processInfo.systemUptime - started
            if time >= director.duration {
                let next = (tour.stations.firstIndex(of: target) ?? 0) + 1
                tour.visit(next < tour.stations.count ? next : 0)
            } else { advance(to: time) }
            do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
        }
    }

    func advance(to time: Double) {
        elapsed = time
        let beats = director.beats
        while index + 1 < beats.count, beats[index + 1].time <= time {
            index += 1
            if let cue = beat.cue { lastClick = beat.clicks ? cues[cue] : nil }
            perform(beat.event)
        }
        let phase = time - beat.time
        switch beat.event {
        case .listen:
            model.agent.rms = 0.45 + 0.23 * sin(phase * 28) + 0.13 * cos(phase * 18)
        case .type:
            let message = "帮我精简监控看板的每日简报，先列出高危问题，再展示关键指标。"
            let end = min(message.count, Int(phase * 26) + 1)
            model.agent.prompt = String(message.prefix(end))
            model.agent.streaming = end < message.count
        case .hover:
            let count = model.token.report?.periods.count ?? 0
            chartHover = Int(chartFraction * Double(count))
        default: break
        }
    }

    var chartFraction: Double {
        0.44 + 0.27 * SpriteClips.ease(elapsed - beat.time, 0, 1.7)
    }

    private func perform(_ event: TourBeat.Event) {
        let agent = model.agent
        let board = model.board
        switch event {
        case .folders: agent.routing.presented = true
        case .dismissScope: agent.routing.presented = false
        case .listen:
            agent.stage = .listening
            agent.pose = .listening
        case .type:
            agent.stage = .composing
            agent.pose = .readyToConfirm
            agent.candidates = Array(Scenes.destinations.prefix(1))
        case .send:
            agent.stage = .dispatched
            agent.pose = .dispatching
            agent.flight.receipt = Scenes.receipt
            agent.flight.start = Date()
        case .arrival:
            agent.flight.start = nil
            agent.flight.arrived = true
            agent.flight.landing = true
            agent.stage = .idle
            agent.pose = .idle
            model.delivery.data = sent
        case .leaveChart: chartHover = nil
        case .month: withAnimation(.easeOut(duration: 0.32)) { model.token.range = 2 }
        case .clients: model.token.detailTab = 1
        case .grid: board.showGrid()
        case .finding: board.openPin("polling", fromGrid: true)
        case .handle:
            if let i = board.snapshot.entries.firstIndex(where: { $0.id == "polling" }) {
                board.snapshot.entries[i].pin.status = .active
                board.snapshot.entries[i].pin.linkedTaskID = "polling"
                board.snapshot.entries[i].progress = 55
                model.delivery.data = tasks
            }
        case .manage: board.tool = .environments
        case .inspect: model.delivery.selected = model.delivery.decision?.id
        case .dismissDrawer: model.delivery.selected = nil
        case .projects: model.delivery.layout = 1
        case .stages: withAnimation(.easeInOut(duration: 0.38)) { model.settingsSection = 3 }
        default: break
        }
    }
}
