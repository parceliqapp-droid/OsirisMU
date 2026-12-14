import AppKit
import OsirisCore

/// The text of one output area (the main window or a spawn). The lines live here,
/// so switching tabs or rebuilding views never loses scrollback.
@MainActor
final class OutputPane: ObservableObject, Identifiable {
    let id = UUID()
    let name: String
    let storage = NSTextStorage()
    private(set) var scrollback: Scrollback
    private var lengths: [Int] = []
    /// Lines added since the user last looked at this pane.
    @Published var unseen = 0
    /// Lines that matched a highlight since the user last looked.
    @Published var unseenHighlights = 0
    @Published var prompt: StyledLine?

    /// Text views showing this pane, so they can keep scrolled to the bottom.
    var onAppend: (() -> Void)?

    init(name: String, maxLines: Int) {
        self.name = name
        scrollback = Scrollback(maxLines: maxLines)
    }

    func append(_ lines: [OutputLine], renderer: Renderer) {
        guard !lines.isEmpty else { return }
        storage.beginEditing()
        for line in lines {
            let text = renderer.render(line)
            storage.append(text)
            lengths.append(text.length)
            let dropped = scrollback.append(line)
            if dropped > 0 {
                let n = min(dropped, lengths.count)
                let total = lengths.prefix(n).reduce(0, +)
                lengths.removeFirst(n)
                storage.deleteCharacters(in: NSRange(location: 0, length: min(total, storage.length)))
            }
            unseen += 1
            if line.highlighted { unseenHighlights += 1 }
        }
        storage.endEditing()
        onAppend?()
    }

    func clear() {
        scrollback.clear()
        lengths.removeAll()
        storage.setAttributedString(NSAttributedString())
    }

    /// Redraws every line, for example after the theme or font changes.
    func rerender(_ renderer: Renderer) {
        let all = NSMutableAttributedString()
        lengths.removeAll()
        for line in scrollback.lines {
            let t = renderer.render(line)
            lengths.append(t.length)
            all.append(t)
        }
        storage.setAttributedString(all)
        onAppend?()
    }

    func markSeen() {
        if unseen != 0 { unseen = 0 }
        if unseenHighlights != 0 { unseenHighlights = 0 }
    }

    var plainText: String { scrollback.lines.map(\.text).joined(separator: "\n") }
}
