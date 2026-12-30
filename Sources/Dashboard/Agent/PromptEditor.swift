import SwiftUI

final class PromptText: NSTextView {
    weak var state: AgentState?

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
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        if !hasMarkedText() { state?.edited(string) }
    }

    override func paste(_ sender: Any?) {
        if state?.attach(.general) != true { super.pasteAsPlainText(sender) }
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 {
            if event.modifierFlags.contains(.shift) { insertNewlineIgnoringFieldEditor(nil) }
            else { state?.send() }
            return
        }
        super.keyDown(with: event)
    }
}

struct PromptEditor: NSViewRepresentable {
    let state: AgentState

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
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
        editor.textColor = NSColor(HudPalette.primary)
        editor.insertionPointColor = NSColor(HudPalette.soft)
        editor.selectedTextAttributes = [.backgroundColor: NSColor(HudPalette.accent.opacity(0.55))]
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
        editor.setAccessibilityLabel("提示词")
        scroll.documentView = editor
        editor.unregisterDraggedTypes()
        state.editor = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? PromptText else { return }
        editor.isEditable = !state.locked
        if editor.string != state.prompt, !editor.hasMarkedText() {
            editor.string = state.prompt
            editor.setSelectedRange(NSRange(location: (state.prompt as NSString).length, length: 0))
        }
        if state.focusRequested { editor.requestInput() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, let editor = nsView.documentView as? PromptText,
              let manager = editor.layoutManager, let container = editor.textContainer else { return nil }
        container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let textHeight = max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
        let cap: CGFloat = state.attachments.isEmpty ? 160 : 133
        let available = min(cap, proposal.height ?? cap)
        return .init(width: width, height: max(19, min(available, ceil(textHeight + 1))))
    }
}
