import SwiftUI
import Instrument

struct SettingsStagesSection: View {
    let config: ConfigState
    let columns: Bool
    private var workflow: WorkflowConfig { config.value.workflow }
    @State private var draft: StageDefinition?
    @State private var moreOpen = false

    private var preview: WorkflowConfig {
        var value = workflow
        guard let draft else { return value }
        if value.outside?.id == draft.id { value.outside = draft }
        else if let i = value.stages.firstIndex(where: { $0.id == draft.id }) { value.stages[i] = draft }
        return value
    }

    private func previewName(_ stage: StageDefinition) -> (String?) -> Void {
        { name in
            draft = name.map { text in
                var item = stage
                item.name = text
                return item
            }
        }
    }

    var body: some View {
        let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                             : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(workflow.stages.enumerated()), id: \.element.id) { index, stage in
                    row(stage, index)
                }
                ActionButton("新增阶段", icon: "plus", kind: .outline, action: add).controlID("settings-add-stage")
                Hairline().padding(.vertical, 6)
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal").ui(14, .medium, Theme.control).accessibilityHidden(true)
                    Text("确认阶段").ui(13, .medium)
                    Spacer()
                    SelectMenu(value: workflow.stages.first { $0.role == .approval }?.id ?? "",
                               options: approvalOptions, choose: selectApproval)
                        .controlID("stage-approval")
                }
                FoldHeader(title: workflow.outside == nil ? "更多选项" : "更多选项 · 流程外已开启",
                           expanded: moreOpen, fullWidth: true) {
                    moreOpen.toggle()
                }.controlID("settings-stage-more")
                if moreOpen {
                    ToggleSwitch(title: "流程外单列", value: Binding(get: { workflow.outside != nil }, set: { toggleOutside($0) }))
                        .controlID("settings-outside")
                    if let outside = workflow.outside {
                        HStack {
                            Text("栏位名称").ui(13)
                            SettingField(title: "栏位名称", value: outside.name, preview: previewName(outside)) { name in
                                config.save { $0.workflow.outside?.name = name }
                            }.controlID("stage-outside-name")
                        }
                    }
                }
            }
            .padding(14).frame(width: columns ? 438 : nil).surfaceCard(radius: 12)
            VStack(alignment: .leading, spacing: 16) {
                Text("流水线预览").ui(14, .semibold)
                StageMiniPreview(preview)
                if moreOpen, let outside = preview.outside {
                    let name = outside.name
                    Text(name.isEmpty || name == "流程外" ? "流程外" : "流程外 · \(name)")
                        .ui(12.5, .medium, Theme.ink2).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.inset, in: Capsule()).controlID("preview-outside")
                }
            }.padding(14).surfaceCard(radius: 12).controlID("settings-preview")
        }
    }

    private var approvalOptions: [SelectOption<String>] {
        [.init("", "无")] + workflow.stages.dropFirst().filter { $0.role != .terminal }.map { .init($0.id, $0.name) }
    }

    private func selectApproval(_ id: String) {
        config.save { draft in
            for i in draft.workflow.stages.indices where draft.workflow.stages[i].role != .terminal {
                draft.workflow.stages[i].role = draft.workflow.stages[i].id == id ? .approval : .normal
            }
        }
    }

    private func row(_ stage: StageDefinition, _ index: Int) -> some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1)).ui(13, .medium, Theme.ink2).monospacedDigit().frame(width: 32)
            SettingField(title: "阶段名称", value: stage.name, preview: previewName(stage)) { name in
                edit(stage.id) { $0.name = name }
            }.controlID("stage-name-\(stage.id)")
            Group {
                if stage.role == .approval { Text("确认").ui(12, .medium, Theme.waiting) }
                else if stage.role == .terminal { Text("终点").ui(12, .medium, Theme.done) }
                else { Color.clear.frame(height: 1) }
            }.frame(width: 32)
            if stage.role == .terminal {
                Text("100%").ui(13, .medium).frame(width: 58)
                Spacer().frame(width: 82)
            } else {
                HStack(spacing: 3) {
                    SettingField(title: "进度", value: String(stage.progress), preview: { text in
                        guard let text, let number = Int(text), (0...100).contains(number) else { draft = nil; return }
                        var item = stage
                        item.progress = number
                        draft = item
                    }) { text in
                        edit(stage.id) {
                            guard let progress = Int(text), (0...100).contains(progress) else {
                                throw Problem("进度请填 0 到 100 的整数。")
                            }
                            $0.progress = progress
                        }
                    }.controlID("stage-progress-\(stage.id)")
                    Text("%").ui(12)
                }.frame(width: 58)
                HStack(spacing: 4) {
                    SettingsOrder(index: index, count: workflow.stages.count - 1) { offset in
                        config.save { draft in
                            guard let i = draft.workflow.stages.firstIndex(where: { $0.id == stage.id }),
                                  draft.workflow.stages.indices.contains(i + offset) else { return }
                            draft.workflow.stages.swapAt(i, i + offset)
                        }
                    }
                    ActionButton("", icon: "trash") { remove(stage.id) }
                        .disabled(workflow.stages.count <= 2).help("删除阶段").accessibilityLabel("删除阶段")
                        .controlID("stage-delete-\(stage.id)")
                }
            }
        }
    }

    private func edit(_ id: String, change: (inout StageDefinition) throws -> Void) {
        config.save { draft in
            guard let index = draft.workflow.stages.firstIndex(where: { $0.id == id }) else { return }
            try change(&draft.workflow.stages[index])
        }
    }

    private func add() {
        config.save { draft in
            let index = draft.workflow.stages.count - 1
            var number = index + 1
            while draft.workflow.resolve("阶段 \(number)") != nil { number += 1 }
            let previous = draft.workflow.stages[index - 1].progress
            draft.workflow.stages.insert(.init(id: "stage-" + UUID().uuidString.lowercased(), name: "阶段 \(number)",
                                                progress: (previous + 100) / 2), at: index)
        }
    }

    private func toggleOutside(_ enabled: Bool) {
        if enabled {
            config.save { $0.workflow.outside = .init(id: "other", name: "流程外", progress: 0) }
        } else if let outside = workflow.outside { remove(outside.id) }
    }

    private func remove(_ id: String) {
        config.save { draft in
            let steps = draft.collaboration.loops.flatMap(\.steps)
            guard !steps.contains(where: { $0.stageID == id }) else {
                throw Problem("协作步骤仍在使用这个阶段，请先在第 2 步更换。")
            }
            draft.workflow.rules.removeAll { $0.to == id }
            if draft.workflow.outside?.id == id { draft.workflow.outside = nil }
            else { draft.workflow.stages.removeAll { $0.id == id && $0.role != .terminal } }
        }
    }
}
