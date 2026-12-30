import SwiftUI
import Instrument
import WorkbenchCore

extension BoardRun {
    var failureDetail: String {
        let reason = Evidence.redact(note).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let target = environments.joined(separator: "、")
        return [target, reason.isEmpty ? "未记录失败原因" : reason].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct BoardQuietState: View {
    let state: BoardState
    let run: BoardRun?
    @Environment(Workspace.self) private var workspace

    private var status: (title: String, detail: String, id: String) {
        let period = state.selectedDay == nil ? "近 7 天" : "当日"
        switch run?.status {
        case "failed": return ("这次巡检没有完成", run?.failureDetail ?? "", "board-failed")
        case "running": return ("等待巡检结果", "本次巡检还没有返回发现。", "board-pending")
        case "done":
            if run?.pinCount == 0 {
                return ("没有发现异常", "\(workspace.agentName) \(period)未发现明显异常或长时间等待。", "board-quiet")
            }
            return ("没有待审阅的发现", "已处理完所选时段的发现。", "board-quiet")
        default:
            if state.snapshot.configuredEnvironments.isEmpty {
                return (state.environmentSetup.title, state.environmentSetup.detail, "board-uninspected")
            }
            return ("还没有巡检结果", "所选时段尚未巡检，可以手动补采。", "board-uninspected")
        }
    }

    private var nextInspection: String {
        guard let plan = state.schedule else {
            return state.pausedSchedule == nil ? "尚未设置自动巡检" : "已暂停自动巡检"
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: plan.timeZone) ?? state.config.monitor.zone
        let now = Date()
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        return "下次巡检　" + (minutes < plan.hour * 60 + plan.minute ? "今天 " : "明天 ") + plan.time
    }

    var body: some View {
        let detail = status
        let names = state.snapshot.configuredEnvironments
        let day = state.selectedDay.map { BoardClock.shortLabel($0, today: state.snapshot.today) } ?? "近 7 天"
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                SpriteView(size: 40, poster: 0).controlID("board-quiet-sprite")
                VStack(alignment: .leading, spacing: 5) {
                    Text(day).ui(12, .medium, Theme.control)
                    Text(detail.title).ui(20, .semibold)
                }
            }
            Text(detail.detail).ui(13.5, .regular, Theme.ink2)
                .lineLimit(run?.status == "failed" ? 1 : nil).help(detail.detail).scrollTargetFrame(detail.detail)
            if !names.isEmpty {
                Hairline()
                HStack(alignment: .top, spacing: 18) {
                    Text("监控环境").ui(12, .medium, Theme.control).padding(.top, 4)
                    ScrollView {
                        BoardWrap(spacing: 9) {
                            ForEach(names, id: \.self) { name in
                                Text(name).ui(13, .medium).padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Theme.inset, in: Capsule())
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 132).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(nextInspection).ui(12.5, .regular, Theme.control)
                    Spacer()
                    ActionButton(run?.status == "failed" ? "重新补采" : "选时段补采", kind: .primary, height: 32) {
                        if let run, run.status == "failed" { state.retryCollection(run) }
                        else { state.toggle(.collector) }
                    }.controlID("board-quiet-collect")
                }
            } else {
                ActionButton(state.environmentSetup.action, kind: .primary, height: 32) {
                    state.tool = .environments
                }.controlID("board-quiet-add")
            }
        }
        .padding(24).frame(maxWidth: 520, alignment: .leading)
        .surfaceCard(radius: 16).controlID(detail.id)
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
