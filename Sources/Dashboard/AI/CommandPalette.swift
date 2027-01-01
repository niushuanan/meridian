import Instrument
import SwiftUI
import WorkbenchCore
import MenuPanel

struct CommandPalette: View {
    let model: Workspace
    @State private var inputFocus = 0
    private var state: CommandState { model.commands }

    private func menuChanged(_ open: Bool) {
        if !open { inputFocus += 1 }
    }

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.10).contentShape(Rectangle()).onTapGesture { state.close() }
            VStack(spacing: 0) {
                input
                if state.busy || state.answer != nil || !state.issue.isEmpty { answer }
                if !state.busy && !model.choices.isEmpty { rows }
                footer
            }
            .frame(width: 618)
            .padding(.bottom, 4)
            .floatingPanel(radius: 12)
        }
        .onChange(of: model.config.value.runtime.provider(for: .interactive), initial: true) { _, provider in
            state.connect(to: provider)
        }
        .onChange(of: model.choices.map(\.id)) { _, ids in
            if !ids.indices.contains(state.index) { state.index = 0 }
        }
    }

    private var input: some View {
        @Bindable var state = state
        return HStack(spacing: 10) {
            MeridianMark(size: 28)
            Text("Meridian").ui(13, .semibold).fixedSize()
            WorkbenchTextField(state.canSteer ? "输入补充指令，按回车追加" : "搜索命令、切换账号，或直接提问", text: $state.query, icon: nil,
                               size: 13, plain: true, focusOnAppear: true,
                               submit: { model.submit() }, cancel: state.escape)
                .accessibilityIdentifier("command-query").id(inputFocus)
            if state.canSteer && !state.query.isEmpty {
                ActionButton("追加", icon: "return", action: state.steer)
            }
            Button { state.escape() } label: { Text("Esc").ui(11.5, .medium, Theme.control) }.focusEffectDisabled().accessibilityLabel(state.query.isEmpty ? "关闭命令栏" : "返回命令列表")
        }.padding(.horizontal, 16).frame(height: 44).ruled()
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                if let brand = BrandLogos.provider(state.ready ? state.option.provider : state.providerName) {
                    BrandSymbol(brand: brand).frame(width: 16, height: 16)
                } else { ModuleIcon(name: "ai-orb", size: 16) }
                Text(state.ready && !state.options.isEmpty ? state.option.label : state.providerName).ui(12.5, .semibold)
                Spacer()
                let checked = state.steps.count { $0.status == "completed" }
                if checked > 0 {
                    Text("已查证 \(checked) 项").ui(11.5, .medium, Theme.done)
                        .padding(.horizontal, 7).frame(height: 20).insetWell(radius: 5, color: Theme.done.opacity(0.09))
                }
                if state.busy {
                    ActionButton("停止", height: 20) { state.resetAnswer() }
                }
            }
            if !state.steps.isEmpty { checks }
            if let call = state.approvals.first, let client = state.client { permission(call, in: client.workspace) }
            if let text = state.answer, !text.isEmpty {
                ScrollView {
                    Text(verbatim: text).ui(13.5).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 150).fixedSize(horizontal: false, vertical: true)
            } else if state.busy && state.approvals.isEmpty {
                Text(state.loading ? "正在连接 \(state.providerName)" : state.thinking ? "正在核对依据" : "正在查证")
                    .ui(12.5, .regular, Theme.ink2)
            }
            if !state.issue.isEmpty {
                Text(verbatim: state.issue).ui(12.5, .regular, Theme.waiting).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).insetWell(radius: 9, color: Theme.grouped)
        .hairline(radius: 9, color: Theme.line).padding(12).ruled()
    }

    private var checks: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                ForEach(state.steps) { step in
                    let complete = step.status == "completed"
                    let failed = step.status == "failed"
                    HStack(spacing: 4) {
                        Image(systemName: complete ? "checkmark" : failed ? "exclamationmark.triangle" : "clock")
                            .ui(10, .medium, failed ? Theme.waiting : complete ? Theme.done : Theme.control)
                        Text(step.title).ui(11.5, .medium, complete ? Theme.done : Theme.ink2)
                    }.padding(.horizontal, 7).frame(height: 23).insetWell(radius: 5, color: Theme.canvas)
                        .hairline(radius: 5).help(failed ? "未能查证" : complete ? "查证完成" : "查证中")
                }
            }
        }.scrollBounceBehavior(.basedOnSize)
    }

    private func permission(_ call: HarnessCall, in workspace: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("等待确认 · " + call.title).ui(12.5, .semibold, Theme.waiting)
            ScrollView {
                Text(verbatim: call.approvalText(in: workspace)).ui(12.5).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }.frame(maxHeight: 88).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ActionButton("允许一次", kind: .primary) { state.approve(.once, call: call) }
                ActionButton("本会话放行", kind: .outline) { state.approve(.session, call: call) }
                    .help("本次会话内再次使用「\(call.title)」时不再询问")
                ActionButton("仅复制文案") { state.approve(.copy, call: call) }
                ActionButton("拒绝") { state.approve(.reject, call: call) }.controlID("command-deny")
            }
        }
        .padding(10).insetWell(radius: 7, color: Theme.waiting.opacity(0.06))
    }

    private var rows: some View {
        let items = model.choices
        let height = CGFloat(min(items.count, state.answer == nil ? 7 : 4) * 34)
        return VStack(alignment: .leading, spacing: 0) {
            Text(state.answer == nil ? "可用操作" : "推荐操作").ui(11, .medium, Theme.control)
                .padding(.horizontal, 16).frame(height: 30)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items.indices, id: \.self) { index in
                            row(items[index], index).id(index)
                        }
                    }
                }
                .frame(height: height)
                .onChange(of: state.index) { reader.scrollTo(state.index) }
                .onChange(of: state.query) { reader.scrollTo(0) }
            }
        }.padding(.bottom, 7)
    }

    private func row(_ command: Command, _ index: Int) -> some View {
        let active = index == state.index
        return Button { model.execute(command) } label: {
            HStack(spacing: 9) {
                Group {
                    switch command.action {
                    case .page(let page): NavIcon(page: page, selected: active)
                    case .task, .digest: NavIcon(page: .pipeline, selected: active)
                    case .today, .efficiency: NavIcon(page: .token, selected: active)
                    case .account: BrandSymbol(brand: .codex)
                    case .ask: Image(systemName: "text.bubble")
                    }
                }.ui(14, .medium, active ? Theme.ink : Theme.ink2).frame(width: 16, height: 16)
                Text(command.title).ui(13, active ? .medium : .regular, Theme.ink).lineLimit(1).truncationMode(.middle)
                if !command.detail.isEmpty { Text(command.detail).ui(11.5, .regular, Theme.ink2).fixedSize() }
                Spacer(minLength: 0)
                if active || !command.shortcut.isEmpty { Text(active ? "↩" : command.shortcut).ui(11.5, .medium, active ? Theme.ink : Theme.control) }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(active ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }.focusEffectDisabled().padding(.horizontal, 6)
        .onContinuousHover { if case .active = $0, state.index != index { state.index = index } }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Text("↑↓ 选择  ·  ↩ 执行").ui(11, .regular, Theme.ink2).fixedSize()
            Spacer(minLength: 0)
            if state.ready, !state.options.isEmpty {
                let models = state.options.map { model in
                    var item = SelectOption(model.id, model.label,
                                            brand: BrandLogos.provider(model.provider) ?? BrandLogos.modelMark(model.id))
                    item.matches = { model.id.localizedCaseInsensitiveContains($0) }
                    return item
                }
                SelectMenu(value: state.option.id, options: models, maxWidth: 184, onOpen: menuChanged) {
                    state.configure("model", value: $0)
                }.disabled(state.busy || state.loading).controlID("command-model")
                if !state.efforts.isEmpty {
                    let labels = ["low": "轻度", "medium": "中等", "high": "高", "xhigh": "极致"]
                    let choices = state.efforts.map { SelectOption($0, (labels[$0] ?? $0) + "思考") }
                    SelectMenu(value: state.effort, options: choices, maxWidth: 82, onOpen: menuChanged) {
                        state.configure("thought_level", value: $0)
                    }.disabled(state.busy || state.loading).controlID("command-effort")
                }
            }
            if let options = state.provider?.accessOptions, !options.isEmpty {
                let policies = options.map { SelectOption($0, $0.rawValue) }
                SelectMenu(value: state.access, options: policies, maxWidth: 106, onOpen: menuChanged) { state.access = $0 }
                    .disabled(state.busy).controlID("command-access")
            }
            Text(state.loading ? "连接中" : state.ready ? "已连接" : state.providerName)
                .ui(11.5, .medium, state.ready && !state.loading ? Theme.done : Theme.control).fixedSize()
        }
        .padding(.horizontal, 14).frame(height: 40).overlay(alignment: .top) { Hairline() }
    }
}
