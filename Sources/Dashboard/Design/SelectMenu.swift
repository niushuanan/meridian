import SwiftUI
import Instrument
import MenuPanel

struct SelectOption<Value: Equatable> {
    let value: Value
    let label: String
    let brand: BrandLogos?
    let detail: String
    let destructive: Bool
    let enabled: Bool
    var matches: ((String) -> Bool)?
    init(_ value: Value, _ label: String, brand: BrandLogos? = nil, detail: String = "",
         destructive: Bool = false, enabled: Bool = true) {
        self.value = value
        self.label = label
        self.brand = brand
        self.detail = detail
        self.destructive = destructive
        self.enabled = enabled
    }
}

struct SelectFooter {
    let title: String
    let id: String
    let perform: () -> Void
}

struct SelectMenu<Value: Equatable>: View {
    let value: Value
    let options: [SelectOption<Value>]
    var maxWidth: CGFloat = 170
    var prompt = "请选择"
    var triggerTitle: String?
    var triggerIcon: String?
    var actions = false
    var pageTitle = false
    var onOpen: ((Bool) -> Void)?
    var footer: SelectFooter?
    let choose: (Value) -> Void
    @State private var open = false
    @State private var hover = false
    private var current: SelectOption<Value>? { options.first { $0.value == value } }

    var body: some View {
        let compact = maxWidth <= 82
        let label = triggerTitle ?? current?.label ?? prompt
        let resting = triggerIcon == nil ? Color.clear : Theme.inset
        Button { open.toggle() } label: {
            Group {
                if actions {
                    Image(systemName: "ellipsis").frame(width: 26, height: 26)
                } else {
                    HStack(spacing: compact ? 4 : 6) {
                        if let triggerIcon { Image(systemName: triggerIcon).accessibilityHidden(true) }
                        if let brand = current?.brand { BrandSymbol(brand: brand).frame(width: 14, height: 14) }
                        Text(label).lineLimit(1)
                        Image(systemName: "chevron.down").ui(9, .medium, Theme.control)
                    }.padding(.horizontal, compact ? 4 : 8).frame(height: SelectMetrics.height)
                }
            }.ui(pageTitle ? 14 : compact ? 12 : 12.5, pageTitle ? .semibold : .medium,
                 pageTitle || open || hover ? Theme.ink : Theme.control)
                .frame(maxWidth: maxWidth).fixedSize(horizontal: true, vertical: true)
                .insetWell(radius: Theme.rowRadius, color: open ? Theme.selection : hover ? Theme.pill : resting)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().help(label)
            .onHover { hover = $0 }.disabled(options.isEmpty)
            .onChange(of: open) { _, showing in onOpen?(showing) }
            .controlLabel(actions ? prompt : label)
            .background {
                if open {
                    let width = SelectMetrics.width(options.count, triggerLimit: maxWidth)
                    let close = { open = false }
                    let list = OptionList(value: value, options: options, width: width, footer: footer, cancel: close) { next in
                        close()
                        choose(next)
                    }
                    SelectAnchor(width: width, panelHeight: list.panelHeight, close: close) { list }
                }
            }
    }
}

private struct OptionList<Value: Equatable>: View {
    let value: Value
    let options: [SelectOption<Value>]
    let width: CGFloat
    let footer: SelectFooter?
    let cancel: () -> Void
    let choose: (Value) -> Void
    @State private var query = ""
    @State private var hovered: Int?
    private var searchable: Bool { options.count > 8 || options.contains { $0.matches != nil } }
    private func rowsHeight(_ count: Int) -> CGFloat { SelectMetrics.row * CGFloat(min(searchable ? 7 : 8, count)) }
    var panelHeight: CGFloat {
        let padding = 2 * SelectMetrics.inset
        let footerHeight = footer == nil ? 0 : Theme.pixel + SelectMetrics.height + padding
        return rowsHeight(options.count) + padding + (searchable ? SelectMetrics.search : 0) + footerHeight
    }
    private var filtered: [Int] {
        options.indices.filter {
            query.isEmpty || options[$0].label.localizedCaseInsensitiveContains(query) || options[$0].matches?(query) == true
        }
    }

    var body: some View {
        let rows = filtered
        VStack(spacing: 0) {
            if searchable {
                WorkbenchTextField("搜索", text: $query, height: SelectMetrics.search, plain: true, focusOnAppear: true,
                    // Return may arrive before SwiftUI redraws the rows for the latest keystroke.
                    submit: { if let first = filtered.first(where: { options[$0].enabled }) { choose(options[first].value) } },
                    cancel: cancel).padding(.horizontal, 12).ruled()
            }
            if rows.isEmpty {
                Text("没有匹配项").ui(12.5, .regular, Theme.control).frame(height: 42)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows, id: \.self) { index in
                            item(options[index], at: index)
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                    .frame(height: rowsHeight(rows.count)).padding(SelectMetrics.inset)
            }
            if let footer {
                Hairline()
                ActionButton(footer.title, height: SelectMetrics.height) {
                    cancel()
                    footer.perform()
                }
                .controlID(footer.id).padding(SelectMetrics.inset).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(width: width).floatingPanel().focusEffectDisabled()
    }

    private func item(_ option: SelectOption<Value>, at index: Int) -> some View {
        let selected = option.value == value
        return Button { choose(option.value) } label: {
            HStack(spacing: 7) {
                if let brand = option.brand { BrandSymbol(brand: brand).frame(width: 15, height: 15) }
                Text(option.label).ui(12.5, selected ? .medium : .regular, option.destructive ? Theme.failed : Theme.ink).lineLimit(1)
                Spacer(minLength: 0)
                if !option.detail.isEmpty { Text(option.detail).ui(11.5, .regular, Theme.control).fixedSize() }
                if selected { Image(systemName: "checkmark").ui(11, .semibold, Theme.ink) }
            }.padding(.horizontal, 8).frame(height: SelectMetrics.row)
                .insetWell(radius: Theme.segRadius, color: selected ? Theme.selection : hovered == index ? Theme.pill : .clear)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().disabled(!option.enabled).onHover { hovered = $0 ? index : nil }
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
