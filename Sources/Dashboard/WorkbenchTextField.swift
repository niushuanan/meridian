import SwiftUI
import MenuPanel

struct WorkbenchTextField: View {
    let prompt: String
    @Binding var text: String
    var icon: String? = "magnifyingglass"
    var height: CGFloat = 30
    var size: CGFloat = 12.5
    var plain = false
    private let secure, digitsOnly: Bool
    var focusOnAppear = false
    var submitOnBlur = false
    var submit: () -> Void = {}
    var cancel: (() -> Void)?
    private var percentage = false
    private var emphasize = false
    @State private var focused = false
    @State private var hovered = false
    @State private var revealed = false

    init(_ prompt: String, text: Binding<String>, icon: String? = "magnifyingglass",
         height: CGFloat = 30, size: CGFloat = 12.5, plain: Bool = false, secure: Bool = false,
         digitsOnly: Bool = false, focusOnAppear: Bool = false, submitOnBlur: Bool = false,
         submit: @escaping () -> Void = {}, cancel: (() -> Void)? = nil) {
        self.prompt = prompt
        _text = text
        self.icon = icon
        self.height = height
        self.size = size
        self.plain = plain
        self.secure = secure
        self.digitsOnly = digitsOnly
        self.focusOnAppear = focusOnAppear
        self.submitOnBlur = submitOnBlur
        self.submit = submit
        self.cancel = cancel
    }

    init(_ prompt: String, percent: Binding<Int>, height: CGFloat = 26, emphasize: Bool = false) {
        self.init(prompt, text: Binding(get: { String(percent.wrappedValue) }, set: { text in
            if let number = Int(text), number != percent.wrappedValue { percent.wrappedValue = number }
        }), icon: nil, height: height)
        percentage = true
        self.emphasize = emphasize
    }

    var body: some View {
        let masked = secure && !revealed
        HStack(spacing: percentage ? 3 : 7) {
            if let icon { Image(systemName: icon).ui(size - 1, .regular, Theme.control) }
            Input(prompt: prompt, value: $text, focused: $focused, size: size,
                  percentage: percentage, emphasize: emphasize, secure: masked, digitsOnly: digitsOnly,
                  autofocus: focusOnAppear, submitOnBlur: submitOnBlur, submit: submit, cancel: cancel)
                .id(masked).frame(height: ceil(size * 1.5)).focusEffectDisabled()
            if percentage { Text("%").ui(11.5, .regular, Theme.control).fixedSize() }
            if secure {
                let label = revealed ? "隐藏密码" : "显示密码"
                ActionButton("", icon: revealed ? "eye.slash" : "eye") { revealed.toggle() }
                    .controlLabel(label).help(label)
            }
        }
        .padding(.horizontal, plain ? 0 : percentage ? 8 : 10)
        .frame(height: height)
        .clipped()
        .background {
            if !plain {
                RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                    .fill(!focused && hovered ? Theme.inset : Theme.canvas)
                    .hairline(color: focused ? Theme.control : Theme.line)
            }
        }
        .onHover { hovered = $0 }
        .focusEffectDisabled()
    }

    private struct Input: NSViewRepresentable {
        let prompt: String
        @Binding var value: String
        @Binding var focused: Bool
        let size: CGFloat
        let percentage, emphasize, secure, digitsOnly: Bool
        let autofocus, submitOnBlur: Bool
        let submit: () -> Void
        let cancel: (() -> Void)?

        final class Field: NSTextField {
            var primary = false
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard primary, window != nil else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, let window = self.window else { return }
                    window.makeFirstResponder(self)
                    if let editor = currentEditor() {
                        editor.selectedRange = NSRange(location: (stringValue as NSString).length, length: 0)
                    }
                }
            }
            override var acceptsFirstResponder: Bool {
                guard super.acceptsFirstResponder else { return false }
                var candidate: NSView? = self
                while let current = candidate {
                    if current.isHidden || current.alphaValue == 0 { return false }
                    candidate = current.superview
                }
                return true
            }

            override func becomeFirstResponder() -> Bool {
                let accepted = super.becomeFirstResponder()
                if accepted, let coordinator = delegate as? Coordinator {
                    coordinator.input.focused = true
                    if coordinator.input.percentage {
                        // AppKit positions the insertion point after granting focus.
                        DispatchQueue.main.async { [weak self] in self?.currentEditor()?.selectAll(nil) }
                    }
                }
                return accepted
            }
        }

        final class Coordinator: NSObject, NSTextFieldDelegate {
            var input: Input
            private var draft = ""
            init(_ input: Input) { self.input = input }
            func controlTextDidBeginEditing(_ note: Notification) {
                input.focused = true
                if input.percentage { draft = input.value }
            }
            func controlTextDidEndEditing(_ note: Notification) {
                input.focused = false
                if input.submitOnBlur { input.submit() }
                guard input.percentage, let field = note.object as? NSTextField else { return }
                input.value = field.stringValue
                field.stringValue = input.value
            }
            func controlTextDidChange(_ note: Notification) {
                guard let field = note.object as? NSTextField else { return }
                let text = field.stringValue
                if input.percentage || input.digitsOnly {
                    guard (!input.percentage || text.utf8.count <= 2) && text.utf8.allSatisfy({ (48...57).contains($0) }) else {
                        field.stringValue = input.percentage ? draft : input.value
                        return
                    }
                }
                if input.percentage { draft = text } else { input.value = text }
            }
            func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
                guard !textView.hasMarkedText() else { return false }
                if command == #selector(NSResponder.insertNewline(_:)) {
                    if input.percentage { control.window?.makeFirstResponder(nil) }
                    else { input.submit() }
                    return true
                }
                if command == #selector(NSResponder.cancelOperation(_:)), let cancel = input.cancel {
                    cancel()
                    return true
                }
                return false
            }
        }
        func makeCoordinator() -> Coordinator { Coordinator(self) }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
            guard let width = proposal.width else { return nil }
            return CGSize(width: width, height: ceil(size * 1.5))
        }

        func makeNSView(context: Context) -> NSTextField {
            let field: NSTextField = secure ? NSSecureTextField(frame: .zero) : Field(frame: .zero)
            (field as? Field)?.primary = autofocus
            field.delegate = context.coordinator
            field.isBordered = false
            field.isBezeled = false
            field.focusRingType = .none
            field.drawsBackground = false
            field.usesSingleLineMode = true
            field.maximumNumberOfLines = 1
            field.clipsToBounds = true
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.setAccessibilityLabel(prompt)
            field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.foregroundColor: Daylight.control])
            field.textColor = Daylight.ink
            field.font = .systemFont(ofSize: size)
            return field
        }

        func updateNSView(_ field: NSTextField, context: Context) {
            context.coordinator.input = self
            field.isEnabled = context.environment.isEnabled
            if percentage {
                let quiet = emphasize && value == "0" && !focused
                field.textColor = quiet ? Daylight.muted : Daylight.ink
                field.font = .monospacedDigitSystemFont(ofSize: size, weight: emphasize && !quiet ? .semibold : .regular)
                if field.currentEditor() != nil { return }
            }
            if field.stringValue != value && (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
                field.stringValue = value
            }
        }
    }
}
