import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct TokenFilterPanel: View {
    static let width: CGFloat = 332
    @Bindable var state: TokenState
    @Binding var rateOpen: Bool
    @Binding var input: String
    let hasConditions: Bool

    private var clients: [SelectOption<String>] {
        [SelectOption("", "全部客户端")] + (state.book?.clients ?? []).map {
            SelectOption($0, TokenState.clientName($0), brand: BrandLogos.client($0))
        }
    }

    private var vendors: [SelectOption<String>] {
        [SelectOption("", "全部厂商")] + state.vendors.map {
            SelectOption($0, $0, brand: BrandLogos.vendorMark($0))
        }
    }

    private var models: [SelectOption<String>] {
        let catalog = state.book?.models ?? []
        return [SelectOption("", "全部模型")] + state.names.map { name in
            let entry = catalog.first { $0.name == name }
            var item = SelectOption(name, name, brand: BrandLogos.modelMark(name, vendor: entry?.vendor ?? ""))
            item.matches = entry?.matches
            return item
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("筛选条件").ui(12.5, .semibold, Theme.ink)
                Spacer()
                ActionButton("重置", height: 22) {
                    state.clearFilters()
                    rateOpen = false
                    input = ""
                }.disabled(!hasConditions && !rateOpen).padding(.trailing, -7)
            }.frame(height: 22)
            Hairline()
            row("粒度") {
                InsetSeg(items: ["每日", "每周", "每月"], selected: $state.grain, compact: true)
                    .controlID("token-grain")
            }
            row("客户端") {
                SelectMenu(value: state.client, options: clients, maxWidth: 238,
                           choose: state.chooseClient).controlID("token-client").padding(.trailing, -8)
            }
            row("厂商") {
                SelectMenu(value: state.vendor, options: vendors, maxWidth: 238,
                           choose: state.chooseVendor).controlID("token-vendor").padding(.trailing, -8)
            }
            row("模型") {
                SelectMenu(value: state.model, options: models, maxWidth: 238) {
                    state.model = $0
                }.controlID("token-model").padding(.trailing, -8)
            }
            Hairline()
            row("币种") {
                InsetSeg(items: ["USD", "CNY"], selected: Binding(
                    get: { state.fx == nil && !rateOpen ? 0 : 1 },
                    set: { unit in
                        rateOpen = unit == 1
                        if !rateOpen { state.fx = nil }
                        input = state.fx.map { String($0) } ?? input
                    }), compact: true).help("选择币种与美元汇率")
            }
            if rateOpen { rateEditor }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: Self.width)
        .floatingPanel(radius: 14, opacity: 1)
        .contentShape(Rectangle())
        .controlID("token-filter-panel")
    }

    private func row<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(label).ui(12.5, .regular, Theme.control).fixedSize()
            Spacer(minLength: 4)
            control()
        }.frame(height: SelectMetrics.height)
    }

    private var rateEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("1 USD =").ui(12, .regular, Theme.control).fixedSize()
                WorkbenchTextField("汇率", text: $input, icon: nil, height: 26, focusOnAppear: true,
                                   submit: applyRate, cancel: { rateOpen = false })
                    .frame(maxWidth: .infinity)
                Text("元").ui(12, .regular, Theme.control).fixedSize()
                ActionButton("应用", kind: .primary, tint: Theme.ink, height: 26, action: applyRate)
                    .disabled(Double(input).map { !$0.isFinite || $0 <= 0 } ?? true)
            }
            Text("仅换算当前显示金额，不改原始账本。").ui(11, .regular, Theme.muted)
        }
        .padding(10)
        .insetWell(radius: 9, color: Theme.inset)
    }

    private func applyRate() {
        guard let rate = Double(input), rate.isFinite, rate > 0 else { return }
        state.fx = rate
        rateOpen = false
    }
}
