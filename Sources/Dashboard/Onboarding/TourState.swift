import AppKit
import Observation
import Instrument

enum TourTarget: String, CaseIterable {
    case agent, token, board, pipeline, settings

    var page: Page {
        switch self {
        case .agent: .agent
        case .token: .token
        case .board: .board
        case .pipeline: .pipeline
        case .settings: .settings
        }
    }
}

@MainActor @Observable final class TourState {
    enum Phase: Equatable { case inactive, welcome, spotlight(Int), finale }
    private(set) var phase = Phase.inactive
    private(set) var showcase: TourShowcase?
    private(set) var failure = ""
    @ObservationIgnored weak var workspace: Workspace?

    var active: Bool { phase != .inactive }
    var stations: [TourTarget] {
        let pages = workspace?.visiblePrimaryPages ?? []
        return TourTarget.allCases.filter { $0 == .settings || pages.contains($0.page) }
    }

    var target: TourTarget? { showcase?.target }

    func replay() {
        finishDemo()
        failure = ""
        phase = .welcome
    }

    func visit(_ index: Int) {
        guard let workspace, stations.indices.contains(index) else { return }
        do {
            let demo = try showcase ?? TourShowcase(for: workspace.config.value)
            demo.start(stations[index])
            showcase = demo
            phase = .spotlight(index)
        } catch {
            failure = error.localizedDescription
            phase = .welcome
        }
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
        showcase?.model.stop()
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
        case 49: showcase?.togglePause()
        default: break
        }
        return true
    }
}
