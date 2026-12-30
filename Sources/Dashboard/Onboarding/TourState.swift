import AppKit
import Observation
import Instrument

enum TourTarget: String, CaseIterable {
    case agent, board, pipeline, toolbar

    var page: Page {
        switch self {
        case .agent: .agent
        case .board: .board
        case .pipeline: .pipeline
        case .toolbar: .settings
        }
    }

    func description(for key: WakeKey) -> String {
        switch self {
        case .agent: "按 \(key == .standard ? "右 Shift" : key.label) 说出任务，选好接收任务的对话，按回车发送。"
        case .board: "查看巡检发现，逐条核对原因和建议，决定哪些交给 Agent 处理。"
        case .pipeline: "多个 Agent 共用一个任务 ID。在这里看进度、处理待确认的事项、查看验收截图。"
        case .toolbar: "在这里配置 AI、协作方式和交付环节。点右侧信息按钮，选择「重播新手指引」。"
        }
    }
}

@MainActor @Observable final class TourState {
    enum Phase: Equatable { case inactive, welcome, spotlight(Int), finale }
    private(set) var phase = Phase.inactive
    private(set) var anchors = [TourTarget: CGRect]()
    @ObservationIgnored weak var workspace: Workspace?
    private var savedCollapsed = false

    var active: Bool { phase != .inactive }
    var stations: [TourTarget] {
        let pages = workspace?.visiblePrimaryPages ?? []
        return TourTarget.allCases.filter { $0 == .toolbar || pages.contains($0.page) }
    }

    var target: TourTarget? {
        guard case .spotlight(let index) = phase else { return nil }
        let visible = stations
        return visible[min(index, visible.count - 1)]
    }

    var targetPage: Page? { target?.page }

    func measure(_ frames: [TourTarget: CGRect]) {
        if active { anchors = frames }
    }

    func replay() {
        guard let workspace else { return }
        if !active { savedCollapsed = workspace.sidebarCollapsed }
        phase = .welcome
        workspace.sidebarCollapsed = false
    }

    func next() {
        switch phase {
        case .inactive: break
        case .welcome: phase = .spotlight(0)
        case .spotlight(let index): phase = index + 1 < stations.count ? .spotlight(index + 1) : .finale
        case .finale: dismiss()
        }
    }

    func back() {
        switch phase {
        case .inactive, .welcome: break
        case .spotlight(let index): phase = index == 0 ? .welcome : .spotlight(index - 1)
        case .finale: phase = .spotlight(stations.count - 1)
        }
    }

    func dismiss(permanent: Bool = true) {
        guard active, let workspace else { return }
        workspace.sidebarCollapsed = savedCollapsed
        phase = .inactive
        anchors = [:]
        if permanent && !workspace.config.value.onboardingDismissed {
            workspace.config.save { $0.onboardingDismissed = true }
        }
        workspace.restoreAfterTour()
    }

    func shortcut(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            return !["w", "q"].contains(event.charactersIgnoringModifiers)
        }
        switch event.keyCode {
        case 53: dismiss()
        case 123: back()
        case 36, 76, 124: next()
        default: break
        }
        return true
    }
}
