import Instrument
import WorkbenchCore

extension Workspace {
    // Keep the shared presentation, user preferences and live services out of the tour.
    static func tourPreview(for original: WorkbenchConfig) -> Workspace {
        let demo = Workspace(profile: nil, root: nil, now: Scenes.now, actions: Scenes.inertConversations)
        var config = Scenes.legacyConfig
        TourEfficiency.configure(&config)
        config.agentDisplayName = original.agentDisplayName
        config.sidebar = original.sidebar
        config.home = original.home
        config.runtime = RuntimeConfig()
        config.collaboration.mode = .free
        demo.config.save { $0 = config }

        demo.agent.poster = 0.4
        demo.agent.routing.overview = Scenes.sampleScope()
        demo.token.unit = .chinese
        demo.token.range = 3
        demo.token.install(TourLedger.sample())

        let delivery = demo.delivery
        delivery.data = Scenes.factory(withHolds: true)
        delivery.stageFocusID = delivery.workflow.approval?.rawValue
        delivery.fixedStageAnchor = .leading
        delivery.installed = delivery.skillAgents.map(\.client)

        let board = demo.board
        board.snapshot = BoardSample.snapshot(now: Scenes.now, latest: delivery.data.tasks.map(\.latest))
        board.selectedDay = board.snapshot.today
        board.schedule = BoardSample.schedule
        board.showBrief()
        demo.settingsSection = 1
        return demo
    }
}
