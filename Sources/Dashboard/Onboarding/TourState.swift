import AppKit
import Observation
import Instrument

enum TourStep: String, CaseIterable, Equatable {
    case commander, overview, accounts, monitor, pipeline

    var page: Page {
        switch self {
        case .commander: .agent
        case .overview: .token
        case .accounts: .accounts
        case .monitor: .board
        case .pipeline: .pipeline
        }
    }

    var shortLabel: String {
        switch self {
        case .commander: "Commander"
        case .overview: "效能总览"
        case .accounts: "账号台"
        case .monitor: "监控看板"
        case .pipeline: "交付流水线"
        }
    }

    var title: String {
        switch self {
        case .commander: "Commander · 开口就派活"
        case .overview: "效能工程总览 · 账单与提交一屏看清"
        case .accounts: "Codex 账号台 · 额度与多号接力"
        case .monitor: "监控看板 · 异常巡检与拍板派修"
        case .pipeline: "交付流水线 · 接通 Agent 自动打卡"
        }
    }

    var summary: String {
        switch self {
        case .commander: "按快捷键或点击精灵说出需求，自动路由到对应项目与对话窗口。"
        case .overview: "Token 账单自动汇总，上一步选好的代码目录已自动点亮本机提交统计。"
        case .accounts: "统一查看 5 小时与 7 天剩余额度，额度见底时可平滑切换备用号。"
        case .monitor: "定时巡检各环境日志并定位根因，你只需审阅简报并一键派修。"
        case .pipeline: "多个 AI 干活自动按阶段打卡，过程清晰透明，你只需在关键节点拍板。"
        }
    }

    var skipLabel: String {
        switch self {
        case .accounts: "不用 Codex，跳过"
        case .monitor: "暂无服务器，先跳过"
        default: "先跳过"
        }
    }
}

@MainActor @Observable final class TourState {
    enum Phase: Equatable { case inactive, welcome, concept, spotlight(Int) }
    private(set) var phase = Phase.inactive
    @ObservationIgnored weak var workspace: Workspace?
    private var savedCollapsed: Bool?
    private var savedPage: Page?
    private var savedOverviewTab = 0

    var active: Bool { phase != .inactive }

    var stations: [TourStep] {
        let pages = workspace?.sidebarPages ?? Page.primaryCases.filter { $0 != .pipeline }
        let visible = TourStep.allCases.filter { pages.contains($0.page) }
        return visible.isEmpty ? [.commander] : visible
    }

    var currentStep: TourStep? {
        guard case .spotlight(let index) = phase else { return nil }
        let list = stations
        guard list.indices.contains(index) else { return nil }
        return list[index]
    }

    func replay() {
        guard let workspace else { return }
        if !active {
            savedCollapsed = workspace.sidebarCollapsed
            savedPage = workspace.page
            savedOverviewTab = workspace.overviewTab
        }
        phase = .welcome
        if workspace.config.health == nil, workspace.config.store != nil {
            Task { await workspace.config.detect() }
        }
    }

    func next() {
        switch phase {
        case .inactive: break
        case .welcome: phase = .concept
        case .concept: visit(0)
        case .spotlight(let index):
            if index + 1 < stations.count { visit(index + 1) }
            else { complete() }
        }
    }

    func back() {
        switch phase {
        case .inactive, .welcome: break
        case .concept: phase = .welcome
        case .spotlight(let index):
            if index == 0 {
                restoreSavedView()
                phase = .concept
            } else {
                visit(index - 1)
            }
        }
    }

    private func visit(_ index: Int) {
        guard let workspace else { return }
        let list = stations
        let clamped = min(max(0, index), list.count - 1)
        let step = list[clamped]
        if workspace.sidebarCollapsed { workspace.sidebarCollapsed = false }
        if step == .overview {
            workspace.overviewTab = workspace.config.value.workspaces.contains(where: \.enabled) ? 1 : 0
        }
        workspace.activatePage(step.page)
        phase = .spotlight(clamped)
    }

    func complete() {
        finish(permanent: true, restorePage: true)
    }

    func dismiss(permanent: Bool = true) {
        finish(permanent: permanent, restorePage: true)
    }

    private func finish(permanent: Bool, restorePage: Bool) {
        guard active, let workspace else { return }
        if restorePage, let origin = savedPage {
            workspace.overviewTab = savedOverviewTab
            workspace.activatePage(origin)
        } else {
            workspace.activatePage(workspace.homePage)
        }
        phase = .inactive
        if let collapsed = savedCollapsed { workspace.sidebarCollapsed = collapsed }
        savedCollapsed = nil
        savedPage = nil
        if permanent && !workspace.config.value.onboardingDismissed {
            workspace.config.save { $0.onboardingDismissed = true }
        }
        workspace.restoreAfterTour()
    }

    private func restoreSavedView() {
        guard let workspace, let origin = savedPage else { return }
        workspace.overviewTab = savedOverviewTab
        workspace.activatePage(origin)
    }

    func shortcut(_ event: NSEvent) -> Bool {
        let typing = event.window?.firstResponder is NSTextView || event.window?.firstResponder is NSTextField
        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers ?? ""
            if ["w", "q"].contains(key) { return false }
            if typing && ["a", "c", "v", "x", "z"].contains(key) { return false }
            return true
        }
        if typing {
            if event.keyCode == 53, (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                event.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
        switch event.keyCode {
        case 53: dismiss()
        case 123: back()
        case 36, 76, 124: next()
        default: return true
        }
        return true
    }
}
