import SwiftUI
import Instrument
import WorkbenchCore

@MainActor @Observable final class AgentFlight {
    @ObservationIgnored weak var routing: RouterScopeState?
    var start: Date?
    var receipt: DispatchReceipt?
    var landing = false
    var arrived = false
    var previousCount: Int?
    @ObservationIgnored var activeCount: () -> Int? = { nil }
    @ObservationIgnored var refresh: () -> Void = {}
    @ObservationIgnored private var sequence: Task<Void, Never>?
    @ObservationIgnored private(set) var runway: CloneRunway?

    func clear() {
        sequence?.cancel()
        sequence = nil
        endRun()
        receipt = nil
        landing = false
        arrived = false
        previousCount = nil
    }

    private func endRun() {
        runway?.hide()
        runway = nil
        start = nil
    }

    func launch(_ result: DispatchReceipt, hud: AgentHudPanel?, completed: @escaping @MainActor () -> Void) {
        receipt = result
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let floating = hud != nil
        if let hud {
            previousCount = nil
            refresh()
            if !reduced { runway = CloneRunway(hud: hud, flight: self) }
        }
        start = Date()
        runway?.orderFrontRegardless()
        sequence = Task {
            do {
                try await Task.sleep(for: .seconds(reduced ? 0.25 : CloneMotion.duration))
                endRun()
                if floating {
                    if result.queued || result.taskID.isEmpty {
                        try await Task.sleep(for: .milliseconds(2200))
                    }
                    completed()
                    return
                }
                // The sidebar always uses the ledger's count. A resumed task must not increment twice.
                previousCount = nil
                refresh()
                landing = !result.taskID.isEmpty
                arrived = true
                completed()
                try await Task.sleep(for: .milliseconds(420))
                landing = false
                try await Task.sleep(for: .milliseconds(3180))
                clear()
            } catch { return }
        }
    }
}

struct ArrivalDestination: View {
    let flight: AgentFlight
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        if flight.landing {
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(HudPalette.accent.opacity(0.13))
                .hairline(color: HudPalette.accent.opacity(0.34))
                .transition(reduced ? .opacity : .asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.13)),
                    removal: .opacity.animation(.easeOut(duration: 0.52))))
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct DispatchToast: View {
    let receipt: DispatchReceipt
    let agent: AgentProfile
    var open: (() -> Void)?

    private var title: String {
        if receipt.taskID.isEmpty { return receipt.queued ? "已排队，任务卡未保存" : "已发送，任务卡未保存" }
        return (receipt.queued ? "已排队 · " : "已派发至 ") + (open == nil ? agent.name : agent.name + " / " + receipt.folderName)
    }

    var body: some View {
        HStack(spacing: 8) {
            let icon = open == nil ? "paperplane" : "checkmark"
            Image(systemName: receipt.taskID.isEmpty ? "exclamationmark.triangle" : icon)
                .ui(12, .semibold, receipt.taskID.isEmpty ? HudPalette.warning : open == nil ? HudPalette.secondary : HudPalette.success)
            Text(title).ui(12.5, .medium, HudPalette.primary).lineLimit(1)
            if let open {
                Hairline(axis: .vertical, color: HudPalette.rim).frame(height: 12)
                Button("查看流水线 ↗", action: open)
                    .ui(12.5, .medium, HudPalette.secondary).fixedSize()
                    .buttonStyle(.plain).focusEffectDisabled().controlID("agent-pipeline")
            }
        }
        .padding(.horizontal, 15).frame(height: 36)
        .insetWell(radius: 12, color: HudPalette.surface)
        .transition(.opacity)
    }
}
