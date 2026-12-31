import SwiftUI
import MenuPanel

final class PromptText: NSTextView {
    weak var state: AgentState?
    var setting: PromptEditor.Setting?
    private var cancelling = false
    var streaming = false {
        didSet { if streaming != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard streaming, let window, window.firstResponder !== self, !string.isEmpty else { return }
        let end = NSRange(location: (string as NSString).length, length: 0)
        let caret = convert(window.convertFromScreen(firstRect(forCharacterRange: end, actualRange: nil)), from: nil)
        let mark = NSRect(x: min(caret.minX + 1, bounds.maxX - 2), y: caret.midY - 7, width: 1.6, height: 14)
        let color = NSColor(HudPalette.soft)
        NSGradient(starting: color.withAlphaComponent(0.45), ending: .clear)?
            .draw(in: mark.insetBy(dx: -7, dy: -4), relativeCenterPosition: .zero)
        color.setFill()
        NSBezierPath(roundedRect: mark, xRadius: 0.8, yRadius: 0.8).fill()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, state?.focusRequested == true { requestInput() }
    }

    func requestInput() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, let state, state.editor === self, state.focusRequested,
                  !state.locked, state.panel?.acceptsKeys != false else { return }
            window.makeKey()
            guard window.makeFirstResponder(self), window.firstResponder === self else { return }
            state.focusRequested = false
            let events = state.inputKeys
            state.inputKeys.removeAll()
            // Let the active input method compose from the original key, including the first syllable.
            for event in events { keyDown(with: event) }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        state?.presetMenuOpen = false
        window?.makeKey()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        state?.editing = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        state?.editing = false
        setting?.finish(cancelling ? nil : string)
        cancelling = false
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        if !hasMarkedText() {
            state?.edited(string)
            setting?.change(string)
        }
    }

    override func paste(_ sender: Any?) {
        if state?.attach(.general) != true { super.pasteAsPlainText(sender) }
    }

    override func keyDown(with event: NSEvent) {
        if setting != nil, !hasMarkedText(), event.keyCode == 53 {
            cancelling = true
            window?.makeFirstResponder(nil)
            return
        }
        if let state, !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 {
            if event.modifierFlags.contains(.shift) { insertNewlineIgnoringFieldEditor(nil) }
            else { state.send() }
            return
        }
        super.keyDown(with: event)
    }
}

struct PromptEditor: NSViewRepresentable {
    static let pageTextHeight: CGFloat = 42

    struct Setting {
        let title: String
        let value: String
        let heights: ClosedRange<CGFloat>
        let change: (String) -> Void
        let finish: (String?) -> Void
    }

    let state: AgentState?
    let setting: Setting?

    init(state: AgentState) {
        self.state = state
        setting = nil
    }

    init(setting: Setting) {
        state = nil
        self.setting = setting
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.contentView.drawsBackground = false
        let editor = PromptText(frame: .zero)
        editor.state = state
        editor.focusRingType = .none
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.font = .systemFont(ofSize: 13.5)
        if let setting {
            editor.setting = setting
            editor.textColor = Daylight.ink
            editor.insertionPointColor = Daylight.ink
        } else {
            editor.textColor = NSColor(HudPalette.primary)
            editor.insertionPointColor = NSColor(HudPalette.soft)
            editor.selectedTextAttributes = [.backgroundColor: NSColor(HudPalette.accent.opacity(0.55))]
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        editor.defaultParagraphStyle = style
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = .zero
        editor.textContainer?.widthTracksTextView = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.setAccessibilityLabel(setting?.title ?? "提示词")
        scroll.documentView = editor
        editor.unregisterDraggedTypes()
        state?.editor = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? PromptText else { return }
        if let setting {
            editor.setting = setting
            editor.isEditable = context.environment.isEnabled
            if editor.string != setting.value && !editor.hasMarkedText() {
                editor.string = setting.value
                editor.scrollToBeginningOfDocument(nil)
            }
            return
        }
        guard let state else { return }
        editor.isEditable = !state.locked
        editor.streaming = state.streaming
        if editor.string != state.prompt, !editor.hasMarkedText() {
            editor.string = state.prompt
            let end = NSRange(location: (state.prompt as NSString).length, length: 0)
            editor.setSelectedRange(end)
            if state.streaming { editor.scrollRangeToVisible(end) }
        }
        if state.focusRequested { editor.requestInput() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, let editor = nsView.documentView as? PromptText,
              let manager = editor.layoutManager, let container = editor.textContainer else { return nil }
        if abs(container.containerSize.width - width) > 0.5 {
            container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        }
        manager.ensureLayout(for: container)
        let textHeight = max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
        if let limits = setting?.heights {
            let height = min(limits.upperBound, max(limits.lowerBound, ceil(textHeight + 1)))
            if abs(editor.minSize.height - height) > 0.5 { editor.minSize = NSSize(width: 0, height: height) }
            return CGSize(width: width, height: height)
        }
        let cap: CGFloat = state?.attachments.isEmpty == true ? 160 : 133
        let available = min(cap, proposal.height ?? cap)
        let minimum: CGFloat = state?.floating == true ? 19 : Self.pageTextHeight
        return .init(width: width, height: max(minimum, min(available, ceil(textHeight + 1))))
    }
}
