import AppKit
import Observation
import Instrument

enum TourTarget: String, CaseIterable {
    case agent, token, efficiency, board, pipeline, settings

    var page: Page {
        switch self {
        case .agent: .agent
        case .token, .efficiency: .token
        case .board: .board
        case .pipeline: .pipeline
        case .settings: .settings
        }
    }
}

@MainActor @Observable final class TourState {
    enum Phase: Equatable { case inactive, welcome, spotlight(Int), finale }
    private(set) var phase = Phase.inactive
    private(set) var showcase: Workspace?
    @ObservationIgnored weak var workspace: Workspace?

    var active: Bool { phase != .inactive }
    var stations: [TourTarget] {
        let pages = (showcase ?? workspace)?.visiblePrimaryPages ?? []
        return TourTarget.allCases.filter { $0 == .settings || pages.contains($0.page) }
    }

    var target: TourTarget? {
        guard case .spotlight(let index) = phase else { return nil }
        return stations[index]
    }

    func replay() {
        finishDemo()
        phase = .welcome
    }

    private func visit(_ index: Int) {
        guard let workspace else { return }
        let demo = showcase ?? Workspace.tourPreview(for: workspace.config.value)
        let target = stations[index]
        if target == .efficiency, demo.efficiency.report == nil { TourEfficiency.install(in: demo) }
        demo.overviewTab = target == .efficiency ? 1 : 0
        demo.activatePage(target.page)
        showcase = demo
        phase = .spotlight(index)
    }

    func next() {
        switch phase {
        case .inactive: break
        case .welcome: visit(0)
        case .spotlight(let index):
            if index + 1 < stations.count { visit(index + 1) }
            else { finishDemo(); phase = .finale }
        case .finale: dismiss()
        }
    }

    func back() {
        switch phase {
        case .inactive, .welcome: break
        case .spotlight(let index):
            if index == 0 { replay() } else { visit(index - 1) }
        case .finale: visit(stations.count - 1)
        }
    }

    private func finishDemo() {
        showcase?.stop()
        showcase = nil
    }

    func dismiss(permanent: Bool = true) {
        guard active, let workspace else { return }
        finishDemo()
        phase = .inactive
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
