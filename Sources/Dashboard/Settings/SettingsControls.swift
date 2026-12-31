import SwiftUI
import Instrument

struct SettingsCopyButton: View {
    let config: ConfigState
    var title = "复制提示词"
    var icon = "doc.on.doc"
    var kind: ActionButton.Kind = .primary
    let action: () -> Void
    @State private var copied = false

    var body: some View {
        ActionButton(copied && !title.isEmpty ? "已复制" : title, icon: copied ? "checkmark" : icon, kind: kind,
                     height: kind == .primary ? 34 : 28) {
            action()
            copied = config.error.isEmpty
        }
        .accessibilityLabel(copied ? "已复制" : "复制命令", isEnabled: title.isEmpty)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { copied = false }
        }
    }
}

struct SettingField: View {
    let title: String
    let value: String
    var secure = false
    var digitsOnly = false
    var preview: ((String?) -> Void)?
    let save: (String) -> Void
    @State private var draft: String?

    var body: some View {
        WorkbenchTextField(title, text: Binding(get: { draft ?? value }, set: { text in
            draft = text
            preview?(text)
        }), icon: nil, size: 13, secure: secure, digitsOnly: digitsOnly, submitOnBlur: true, submit: {
            if let draft, draft != value { save(draft) }
            draft = nil
            preview?(nil)
        }, cancel: { draft = nil; preview?(nil) })
    }
}

struct SettingMultilineField: View {
    let title: String
    let value: String
    let heights: ClosedRange<CGFloat>
    let save: (String) -> Void
    @State private var draft: String?

    var body: some View {
        let text = draft ?? value
        let content = (heights.lowerBound - 10)...(heights.upperBound - 10)
        PromptEditor(setting: .init(title: title, value: text, heights: content, change: { draft = $0 }) { result in
            draft = nil
            if let result, result != value { save(result) }
        })
        .overlay(alignment: .topLeading) {
            if text.isEmpty { Text(title).ui(13, .regular, Theme.muted).allowsHitTesting(false) }
        }
        .clipped().padding(.horizontal, 10).padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(Theme.canvas).hairline(color: draft == nil ? Theme.line : Theme.control)
        }
        .focusEffectDisabled()
    }
}

struct SettingsOrder: View {
    let index: Int
    let count: Int
    let move: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ActionButton("", icon: "chevron.up") { move(-1) }
                .disabled(index == 0).accessibilityLabel("上移").help("上移")
            ActionButton("", icon: "chevron.down") { move(1) }
                .disabled(index + 1 >= count).accessibilityLabel("下移").help("下移")
        }
    }
}

// Display argv as editable text. Quoting is local, without invoking a shell.
enum SettingsCommand {
    static func format(_ args: [String]) -> String {
        args.map { part in
            if !part.isEmpty && !part.contains(where: { $0.isWhitespace || "'\"\\".contains($0) }) { return part }
            return "\"" + part.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }.joined(separator: " ")
    }

    static func parse(_ text: String) throws -> [String] {
        var arguments = [String](), part = ""
        var quote: Character?
        var escaping = false, active = false
        for character in text {
            if escaping { part.append(character); escaping = false }
            else if character == "\\", quote != "'" { escaping = true }
            else if let end = quote {
                if character == end { quote = nil } else { part.append(character) }
            } else if character == "\"" || character == "'" { quote = character }
            else if character.isWhitespace {
                if active { arguments.append(part); part = ""; active = false }
                continue
            } else { part.append(character) }
            active = true
        }
        guard quote == nil && !escaping else { throw Problem("请补全命令中的引号或转义字符。") }
        if active { arguments.append(part) }
        return arguments
    }
}
