import SwiftUI
import Instrument

struct SettingsPresetCard: View {
    let config: ConfigState
    @State private var presetID = ""

    var body: some View {
        let list = config.value.routing.presets
        let selected = list.first { $0.id == presetID } ?? list.first
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("常用指令预设").ui(15, .semibold).fixedSize()
                Spacer(minLength: 0)
                if let selected {
                    SelectMenu(value: selected.id, options: list.map { SelectOption($0.id, $0.name) }, maxWidth: 128) {
                        presetID = $0
                    }.controlID("preset-select")
                    ActionButton("", icon: "trash") {
                        config.save { draft in draft.routing.presets.removeAll { $0.id == selected.id } }
                    }.help("删除预设").accessibilityLabel("删除预设").controlID("preset-delete")
                }
                ActionButton("", icon: "plus", kind: .outline) {
                    let id = UUID().uuidString.lowercased()
                    if config.save({ $0.routing.presets.append(.init(id: id, name: "预设 \(list.count + 1)", suffix: "")) }) {
                        presetID = id
                    }
                }.help("新增预设").accessibilityLabel("新增预设").controlID("preset-add")
            }
            if let item = selected {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text("名称").ui(12.5, .medium, Theme.control)
                        SettingField(title: "预设名称", value: item.name) { update(item.id, \.name, $0) }
                            .controlID("preset-name")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("适用场景").ui(12.5, .medium, Theme.control)
                        SettingMultilineField(title: "例如，检查交付结果时", value: item.routingHint,
                                              heights: 44...88) { update(item.id, \.routingHint, $0) }
                            .controlID("preset-hint")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("附加指令").ui(12.5, .medium, Theme.control)
                        SettingMultilineField(title: "随正文一起发送", value: item.suffix,
                                              heights: 88...168) { update(item.id, \.suffix, $0) }
                            .controlID("preset-suffix")
                    }
                }.id(item.id)
            } else {
                Text("点击 + 保存常用指令").ui(12.5, .regular, Theme.control)
            }
        }.padding(16).surfaceCard(radius: 12)
    }

    private func update(_ id: String, _ key: WritableKeyPath<RoutingConfig.Preset, String>, _ text: String) {
        config.save { draft in
            guard let i = draft.routing.presets.firstIndex(where: { $0.id == id }) else { return }
            if key == \.name && text.isEmpty { throw Problem("请填写预设名称。") }
            draft.routing.presets[i][keyPath: key] = text
        }
    }
}
