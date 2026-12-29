import SwiftUI
import Instrument
import WorkbenchCore

struct BoardView: View {
    @Bindable var state: BoardState
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var kindOptions: [SelectOption<String>] {
        [SelectOption("", "全部类型"),
         SelectOption(BoardPinKind.frontend.rawValue, "前端 UI"),
         SelectOption(BoardPinKind.backend.rawValue, "后端 Bug")]
    }

    private var envOptions: [SelectOption<String>] {
        [SelectOption("", "全部环境")] + state.snapshot.environments.map { SelectOption($0, $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(page: .board) { compact in
                TracklessSeg(items: ["每日推送", "往期沉淀"], selected: $state.tab, compact: compact)
                    .controlID("board-tabs")
                Spacer(minLength: 4)
                if state.tab == 0 {
                    SelectMenu(value: state.kindFilter?.rawValue ?? "", options: kindOptions, maxWidth: 112) { raw in
                        state.kindFilter = BoardPinKind(rawValue: raw)
                    }.controlID("board-kind-filter")
                    SelectMenu(value: state.envFilter, options: envOptions, maxWidth: 132) { next in
                        state.envFilter = next
                    }.controlID("board-env-filter")
                }
                ActionButton(compact ? "采集" : "选时段采集", icon: "plus", kind: .outline) {
                    state.welcomeHidden = true
                    state.selectedPinID = nil
                    state.collectorOpen.toggle()
                }.controlID("board-collect-trigger")
            }
            ZStack {
                if state.tab == 0 {
                    BoardCanvasView(state: state) { taskID in
                        workspace.navigate(.pipeline, id: taskID.isEmpty ? "" : "work:" + taskID)
                    }
                } else {
                    BoardArchiveView(state: state) { taskID in
                        workspace.navigate(.pipeline, id: taskID.isEmpty ? "" : "work:" + taskID)
                    }
                }
                if state.showingWelcome {
                    backdrop { state.dismissWelcome() }
                    BoardWelcomeCard(state: state)
                        .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.98)))
                }
                if let entry = state.selectedEntry {
                    backdrop { state.selectedPinID = nil }
                    BoardPinSheet(state: state, entry: entry) { taskID in
                        state.selectedPinID = nil
                        workspace.navigate(.pipeline, id: taskID.isEmpty ? "" : "work:" + taskID)
                    }
                    .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.98)))
                }
                if state.collectorOpen {
                    Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { state.collectorOpen = false }
                    VStack {
                        HStack {
                            Spacer()
                            BoardCollectorCard(state: state)
                                .padding(.top, 10).padding(.trailing, 20)
                        }
                        Spacer()
                    }
                    .transition(reduced ? .identity : .opacity)
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: state.selectedPinID)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: state.collectorOpen)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: state.showingWelcome)
            .overlay(alignment: .bottom) {
                if !state.notice.isEmpty {
                    Text(state.notice)
                        .ui(12, .medium, state.noticeError ? Theme.failed : Theme.ink)
                        .padding(.horizontal, 14).frame(height: 32)
                        .floatingPanel(radius: 16).padding(.bottom, 64)
                        .allowsHitTesting(false)
                }
            }
        }
        .background(Theme.canvas)
    }

    private func backdrop(_ dismiss: @escaping () -> Void) -> some View {
        Button(action: dismiss) {
            Theme.canvas.opacity(0.45).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().accessibilityHidden(true)
    }
}

enum BoardSample {
    static func snapshot(now: Date) -> BoardSnapshot {
        let cal = Calendar(identifier: .gregorian)
        func day(_ offset: Int) -> String {
            BoardClock.dayKey(cal.date(byAdding: .day, value: offset, to: now) ?? now)
        }
        let pins: [BoardPin] = [
            BoardPin(id: "p-ui-1", day: day(0), environment: "客户集群", kind: .frontend,
                     title: "对话长任务等待缺乏阶段提示，导致高频重复点击", summary: "42 次卡顿 · 18.4s",
                     metrics: [.init("42 次", "昨日触发"), .init("18.4s", "平均等待"), .init("14 次", "中途取消重发")],
                     evidence: "集中在跨店汇总对话，超过 8s 无反馈时用户频繁重复发送或刷新。",
                     origin: "12 月 19 日前端重构流式消息气泡时去掉了旧版底部长条 loading，当时为了追求简洁；但跨店 SQL 工具调用耗时超过 10 秒时气泡里一片空白，用户以为卡死了。",
                     proposal: "在消息气泡内嵌入轻量阶段胶囊（读取门店数据 → 汇总计算 → 生成图表），右侧收进「后台继续」，不新增弹窗与顶栏。",
                     posX: 0.42, posY: 0.40, createdAt: now, updatedAt: now),
            BoardPin(id: "p-ui-2", day: day(0), environment: "线上主站", kind: .frontend,
                     title: "导出切换筛选保留条件", summary: "19 次重复点选",
                     metrics: [.init("19 次", "重复切换"), .init("6 家", "受影响门店")],
                     evidence: "切换门店后筛选条件被重置，用户反复重选日期与状态。",
                     proposal: "按工作台会话记住上次筛选条件，顶部给一键重置。",
                     posX: 0.56, posY: 0.22, createdAt: now, updatedAt: now),
            BoardPin(id: "p-be-1", day: day(0), environment: "线上主站", kind: .backend,
                     title: "多门店并发导出报表引发连接池阻塞与 504 超时", summary: "27 次 504 超时",
                     metrics: [.init("27 次", "昨日 504 超时"), .init("19.2s", "峰值耗时"), .init("6 家", "门店受影响")],
                     evidence: "集中在每日 18:00 结账高峰，同步查询长时间占用主库连接导致后续请求排队超时。",
                     origin: "12 月 24 日后端修复导出乱码时顺手把分页拉取改成了单事务同步全量导出，当时是为了保证多表快照一致；但高峰期 6 家门店一起点导出，直接把主库连接池占满。",
                     proposal: "导出请求即时入队 → 异步 Worker 流式分页 → 毫秒响应 · 完成自动推送下载",
                     modules: "export-worker / report-service · 预估改动约 3 个文件 · 不影响现有导出接口契约",
                     rawSample: "POST /api/v1/reports/export 504 Gateway Time-out (19240ms) pool_wait_timeout",
                     posX: 0.64, posY: 0.50, createdAt: now, updatedAt: now),
            BoardPin(id: "p-flow-1", day: day(0), environment: "线上主站", kind: .frontend,
                     title: "跨店数据导出加速", summary: "Codex 开发中 65%",
                     status: .active, linkedTaskID: "demo-1", posX: 0.68, posY: 0.66, createdAt: now, updatedAt: now),
            BoardPin(id: "p-fade-1", day: day(-2), environment: "客户集群", kind: .frontend,
                     title: "CSV 导入锚点定位", summary: "2 天未看", posX: 0.30, posY: 0.28, createdAt: now, updatedAt: now),
            BoardPin(id: "p-dec-1", day: day(-2), environment: "线上主站", kind: .frontend,
                     title: "为工作台增加独立二级侧栏导航", status: .declined,
                     declinedReason: "保持极简，不加二级侧栏", posX: 0.28, posY: 0.68, createdAt: now, updatedAt: now)
        ]
        return BoardSnapshot(pins: pins, runs: [], workItems: [], seenWelcomeDay: "",
                             configuredEnvironments: ["客户集群", "线上主站"], now: now)
    }
}
