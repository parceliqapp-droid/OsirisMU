import AppKit
import SwiftUI
import OsirisCore

// MARK: - Output

/// A read-only text view showing an OutputPane. It sticks to the bottom as text
/// arrives unless you've scrolled up, and ⌘F opens a find bar.
struct OutputTextView: NSViewRepresentable {
    @ObservedObject var pane: OutputPane
    var theme: Theme
    /// Called when the user starts typing while the output has focus.
    var onTypeKey: ((NSEvent) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true

        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        pane.storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = OutputNSTextView(frame: .zero, textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.textContainerInset = NSSize(width: 12, height: 10)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.linkTextAttributes = [.cursor: NSCursor.pointingHand, .underlineStyle: NSUnderlineStyle.single.rawValue]
        tv.onTypeKey = onTypeKey
        scroll.documentView = tv

        context.coordinator.attach(scroll: scroll, textView: tv, layout: layout, pane: pane)
        apply(theme, scroll, tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? OutputNSTextView else { return }
        tv.onTypeKey = onTypeKey
        if context.coordinator.pane !== pane {
            context.coordinator.detach()
            let layout = tv.layoutManager!
            pane.storage.addLayoutManager(layout)
            context.coordinator.attach(scroll: scroll, textView: tv, layout: layout, pane: pane)
        }
        apply(theme, scroll, tv)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    private func apply(_ theme: Theme, _ scroll: NSScrollView, _ tv: NSTextView) {
        tv.backgroundColor = theme.background
        scroll.backgroundColor = theme.background
        tv.selectedTextAttributes = [.backgroundColor: theme.selection]
        scroll.scrollerKnobStyle = theme.isDark ? .light : .dark
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var scroll: NSScrollView?
        weak var textView: NSTextView?
        weak var layout: NSLayoutManager?
        var pane: OutputPane?
        var stickToBottom = true
        private var observer: NSObjectProtocol?

        func attach(scroll: NSScrollView, textView: NSTextView, layout: NSLayoutManager, pane: OutputPane) {
            self.scroll = scroll
            self.textView = textView
            self.layout = layout
            self.pane = pane
            scroll.contentView.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateStick() }
            }
            pane.onAppend = { [weak self] in self?.didAppend() }
            DispatchQueue.main.async { [weak self] in self?.scrollToBottom() }
        }

        func detach() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let layout, let pane {
                pane.storage.removeLayoutManager(layout)
                pane.onAppend = nil
            }
            pane = nil
        }

        private func updateStick() {
            guard let scroll, let doc = scroll.documentView else { return }
            let visible = scroll.contentView.bounds
            stickToBottom = visible.maxY >= doc.frame.height - 24
        }

        private func didAppend() {
            if stickToBottom { scrollToBottom() }
        }

        func scrollToBottom() {
            guard let textView else { return }
            textView.scrollToEndOfDocument(nil)
            stickToBottom = true
        }
    }
}

final class OutputNSTextView: NSTextView {
    var onTypeKey: ((NSEvent) -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control])
        if mods.isEmpty, let onTypeKey, let chars = event.characters, !chars.isEmpty,
           !(event.specialKey != nil && event.keyCode != 36) {
            onTypeKey(event)
        } else {
            super.keyDown(with: event)
        }
    }
}

// MARK: - Input

/// What a key press in the input should do.
struct InputActions {
    var submit: (String) -> Void
    var historyPrevious: (String) -> String?
    var historyNext: () -> String?
    var complete: (String) -> String?
    var macro: (String) -> Bool
}

/// The command input. Return sends, ⇧/⌥-Return adds a line, ↑/↓ walk history,
/// Tab completes a word from recent output, Escape clears.
struct InputTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var font: NSFont
    var theme: Theme
    var placeholder: String
    var actions: InputActions
    var focusToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let tv = InputNSTextView()
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.textContainerInset = NSSize(width: 8, height: 7)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = context.coordinator
        tv.coordinator = context.coordinator
        tv.drawsBackground = false
        scroll.documentView = tv
        context.coordinator.textView = tv
        update(tv)
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? InputNSTextView else { return }
        if tv.string != text {
            tv.string = text
            tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.recalcHeight()
        }
        update(tv)
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        }
    }

    private func update(_ tv: InputNSTextView) {
        tv.font = font
        tv.textColor = theme.foreground
        tv.insertionPointColor = theme.echo
        tv.placeholder = placeholder
        tv.placeholderColor = theme.timestamp
        tv.typingAttributes = [.font: font, .foregroundColor: theme.foreground]
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InputTextView
        weak var textView: InputNSTextView?
        var lastFocusToken = 0

        init(_ parent: InputTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
            recalcHeight()
        }

        func recalcHeight() {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc).height + tv.textContainerInset.height * 2
            let line = parent.font.boundingRectForFont.height
            let h = min(max(used, line + 16), line * 8 + 16)
            if abs(h - parent.height) > 0.5 {
                DispatchQueue.main.async { self.parent.height = h }
            }
        }

        func setText(_ s: String) {
            guard let tv = textView else { return }
            tv.string = s
            tv.setSelectedRange(NSRange(location: (s as NSString).length, length: 0))
            parent.text = s
            recalcHeight()
        }

        func handle(_ event: NSEvent, in tv: InputNSTextView) -> Bool {
            if let key = KeyNames.string(for: event), parent.actions.macro(key) { return true }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch event.keyCode {
            case 36, 76: // Return, keypad Enter
                if flags.contains(.shift) || flags.contains(.option) { return false }
                let text = tv.string
                parent.actions.submit(text)
                setText("")
                return true
            case 126: // Up
                guard !flags.contains(.shift), isOnFirstLine(tv) else { return false }
                if let prev = parent.actions.historyPrevious(tv.string) { setText(prev) }
                return true
            case 125: // Down
                guard !flags.contains(.shift), isOnLastLine(tv) else { return false }
                if let next = parent.actions.historyNext() { setText(next) }
                return true
            case 48: // Tab
                guard flags.isDisjoint(with: [.shift, .control, .option, .command]) else { return false }
                if let completed = parent.actions.complete(tv.string) { setText(completed) }
                return true
            case 53: // Escape
                setText("")
                return true
            default:
                return false
            }
        }

        private func isOnFirstLine(_ tv: NSTextView) -> Bool {
            let loc = tv.selectedRange().location
            return !(tv.string as NSString).substring(to: min(loc, (tv.string as NSString).length)).contains("\n")
        }

        private func isOnLastLine(_ tv: NSTextView) -> Bool {
            let ns = tv.string as NSString
            let loc = min(tv.selectedRange().location, ns.length)
            return !ns.substring(from: loc).contains("\n")
        }
    }
}

final class InputNSTextView: NSTextView {
    weak var coordinator: InputTextView.Coordinator?
    var placeholder = "" { didSet { needsDisplay = true } }
    var placeholderColor: NSColor = .placeholderTextColor

    override func keyDown(with event: NSEvent) {
        if let coordinator, MainActor.assumeIsolated({ coordinator.handle(event, in: self) }) { return }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, !placeholder.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: placeholderColor]
            let origin = NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5),
                                 y: textContainerInset.height)
            (placeholder as NSString).draw(at: origin, withAttributes: attrs)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}

// MARK: - Key names for macros

enum KeyNames {
    static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
    ]
    static let keypad: [UInt16: String] = [
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
        65: ".", 67: "*", 69: "+", 75: "/", 78: "-", 81: "=",
    ]

    /// A readable name for a key press that can be a macro, such as "F5", "Keypad 8" or "⌃⌥K".
    /// Plain typing keys return nil, so they never trigger macros by accident.
    static func string(for event: NSEvent) -> String? {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods = ""
        if f.contains(.control) { mods += "⌃" }
        if f.contains(.option) { mods += "⌥" }
        if f.contains(.shift) { mods += "⇧" }
        if f.contains(.command) { mods += "⌘" }
        if let name = functionKeys[event.keyCode] { return mods + name }
        if let name = keypad[event.keyCode] { return mods + "Keypad " + name }
        if f.contains(.control) || f.contains(.option) || f.contains(.command),
           let ch = event.charactersIgnoringModifiers?.uppercased(), !ch.isEmpty,
           ch.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0xF700 }) {
            return mods + ch
        }
        return nil
    }
}
