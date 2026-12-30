import SwiftUI
import Instrument

struct SettingsStagesSection: View {
    let config: ConfigState
    let columns: Bool
    private var workflow: WorkflowConfig { config.value.workflow }
    @State private var draft: StageDefinition?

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
                Hairline()
                HStack {
                    ActionButton("新增环节", icon: "plus", kind: .outline, action: add)
                        .controlID("settings-add-stage")
                    Spacer()
                    ToggleSwitch(title: "外轨", value: Binding(get: { workflow.outside != nil }, set: { toggleOutside($0) }))
                        .frame(width: 78).controlID("settings-outside")
                }
                if let outside = workflow.outside {
                    HStack {
                        Text("外轨名称").ui(13)
                        SettingField(title: "外轨名称", value: outside.name, preview: previewName(outside)) { name in
                            config.save { $0.workflow.outside?.name = name }
                        }
                    }
                }
            }
            .frame(width: columns ? 386 : nil)
            VStack(alignment: .leading, spacing: 14) {
                Text("流水线预览").ui(14, .semibold)
                StageMiniPreview(preview)
                if let outside = preview.outside { Text("外轨 · \(outside.name)").ui(13, .medium) }
            }
            .padding(14).surfaceCard().controlID("settings-preview")
        }
    }

    private func row(_ stage: StageDefinition, _ index: Int) -> some View {
        HStack(spacing: 6) {
            Text(String(format: "%02d", index + 1)).ui(13, .medium, Theme.ink2).frame(width: 20)
            SettingField(title: "环节名称", value: stage.name, preview: previewName(stage)) { name in
                edit(stage.id) { $0.name = name }
            }
            .controlID("stage-name-\(stage.id)")
            if stage.role == .terminal {
                Text("100%").ui(13, .medium).frame(width: 56)
                Text("终态").ui(13, .semibold, Theme.done).frame(width: 58)
                Spacer().frame(width: 90)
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
                Button {
                    config.save { draft in
                        for i in draft.workflow.stages.indices {
                            if draft.workflow.stages[i].role == .approval { draft.workflow.stages[i].role = .normal }
                            else if draft.workflow.stages[i].id == stage.id { draft.workflow.stages[i].role = .approval }
                        }
                    }
                } label: {
                    let chosen = stage.role == .approval
                    Text(chosen ? "✓ 拍板" : "拍板").ui(13, .medium, chosen ? Theme.waiting : Theme.ink2)
                        .frame(width: 58, height: 28)
                        .insetWell(radius: 7, color: chosen ? Theme.waiting.opacity(0.10) : .clear)
                        .contentShape(Rectangle())
                }
                .disabled(index == 0).help(index == 0 ? "首个环节需为普通环节" : "设置或取消确认拍板")
                .controlID("stage-approval-\(stage.id)")
                SettingsOrder(index: index, count: workflow.stages.count - 1) { offset in
                    config.save { draft in
                        guard let i = draft.workflow.stages.firstIndex(where: { $0.id == stage.id }),
                              draft.workflow.stages.indices.contains(i + offset) else { return }
                        draft.workflow.stages.swapAt(i, i + offset)
                    }
                }
                ActionButton("", icon: "trash") { remove(stage.id) }
                    .disabled(workflow.stages.count <= 2).help("删除环节").accessibilityLabel("删除环节")
                    .controlID("stage-delete-\(stage.id)")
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
            while draft.workflow.resolve("环节 \(number)") != nil { number += 1 }
            let previous = draft.workflow.stages[index - 1].progress
            draft.workflow.stages.insert(.init(id: "stage-" + UUID().uuidString.lowercased(), name: "环节 \(number)",
                                                progress: (previous + 100) / 2), at: index)
        }
    }

    private func toggleOutside(_ enabled: Bool) {
        if enabled {
            config.save { $0.workflow.outside = .init(id: "other", name: "日常事务", progress: 0) }
        } else if let outside = workflow.outside { remove(outside.id) }
    }

    private func remove(_ id: String) {
        config.save { draft in
            let steps = draft.collaboration.loops.flatMap(\.steps)
            guard !steps.contains(where: { $0.stageID == id }) else {
                throw Problem("协作步骤仍在使用这个环节，请先在第 2 步更换。")
            }
            draft.workflow.rules.removeAll { $0.to == id }
            if draft.workflow.outside?.id == id { draft.workflow.outside = nil }
            else { draft.workflow.stages.removeAll { $0.id == id && $0.role != .terminal } }
        }
    }
}
