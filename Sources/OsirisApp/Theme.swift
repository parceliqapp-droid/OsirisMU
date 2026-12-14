import AppKit
import OsirisCore

/// Colors and font for the output panes.
struct Theme: Identifiable, Hashable {
    var id: String
    var name: String
    var background: NSColor
    var foreground: NSColor
    var echo: NSColor
    var system: NSColor
    var error: NSColor
    var timestamp: NSColor
    var selection: NSColor
    /// The 16 ANSI colors: 0-7 normal, 8-15 bright.
    var ansi: [NSColor]
    var isDark: Bool

    static func hex(_ s: String) -> NSColor {
        guard case .rgb(let r, let g, let b)? = TermColor(hex: s) else { return .textColor }
        return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    static func palette(_ hexes: [String]) -> [NSColor] { hexes.map(hex) }

    static let midnight = Theme(
        id: "midnight", name: "Midnight",
        background: hex("#14161b"), foreground: hex("#d4d7de"), echo: hex("#7aa2f7"), system: hex("#a78bfa"),
        error: hex("#f7768e"), timestamp: hex("#565f73"), selection: hex("#2e3a59"),
        ansi: palette(["#1d2029", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5",
                       "#565f89", "#ff8ea4", "#b9f27c", "#ffc777", "#8db0ff", "#c7a9ff", "#a4daff", "#ffffff"]),
        isDark: true)

    static let classic = Theme(
        id: "classic", name: "Classic Terminal",
        background: hex("#000000"), foreground: hex("#c0c0c0"), echo: hex("#00a0ff"), system: hex("#ffff55"),
        error: hex("#ff5555"), timestamp: hex("#808080"), selection: hex("#333366"),
        ansi: palette(["#000000", "#aa0000", "#00aa00", "#aa5500", "#0000aa", "#aa00aa", "#00aaaa", "#aaaaaa",
                       "#555555", "#ff5555", "#55ff55", "#ffff55", "#5555ff", "#ff55ff", "#55ffff", "#ffffff"]),
        isDark: true)

    static let nord = Theme(
        id: "nord", name: "Fjord",
        background: hex("#2e3440"), foreground: hex("#d8dee9"), echo: hex("#88c0d0"), system: hex("#b48ead"),
        error: hex("#bf616a"), timestamp: hex("#616e88"), selection: hex("#434c5e"),
        ansi: palette(["#3b4252", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0",
                       "#4c566a", "#d57780", "#b5d19c", "#f0d399", "#94b4d6", "#c49fbf", "#9bd0dd", "#eceff4"]),
        isDark: true)

    static let paper = Theme(
        id: "paper", name: "Paper",
        background: hex("#fbfaf6"), foreground: hex("#2b2b2b"), echo: hex("#2459b0"), system: hex("#7b4fb0"),
        error: hex("#c0262d"), timestamp: hex("#9a9a9a"), selection: hex("#cfe0ff"),
        ansi: palette(["#2b2b2b", "#c0262d", "#3a7d22", "#9a6a00", "#2459b0", "#93379b", "#13808c", "#6e6e6e",
                       "#5c5c5c", "#e0464d", "#4f9a35", "#b88600", "#3d74d1", "#b454bd", "#1d9aa8", "#1a1a1a"]),
        isDark: false)

    static let all: [Theme] = [.midnight, .nord, .classic, .paper]

    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? .midnight }

    func color(_ c: TermColor, isForeground: Bool, bold: Bool, boldIsBright: Bool) -> NSColor? {
        switch c {
        case .default:
            return isForeground ? nil : nil
        case .ansi(let n):
            var idx = Int(n)
            if isForeground, bold, boldIsBright, idx < 8 { idx += 8 }
            return ansi[min(idx, 15)]
        case .palette(let n):
            let (r, g, b) = TermColor.xtermRGB(Int(n))
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        case .rgb(let r, let g, let b):
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }
}

/// Turns styled lines into attributed text using a theme and font settings.
struct Renderer {
    var theme: Theme
    var font: NSFont
    var boldIsBright: Bool
    var showTimestamps: Bool

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var boldFont: NSFont { NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    private var italicFont: NSFont { NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }

    func render(_ out: OutputLine) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 1.5
        if showTimestamps {
            let pad = NSAttributedString(string: Self.timeFormatter.string(from: out.timestamp) + "  ", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: max(9, font.pointSize - 2), weight: .regular),
                .foregroundColor: theme.timestamp,
                .paragraphStyle: para,
            ])
            result.append(pad)
        }
        switch out.kind {
        case .echo:
            result.append(NSAttributedString(string: out.text, attributes: [
                .font: font, .foregroundColor: theme.echo, .paragraphStyle: para,
            ]))
        case .system, .error:
            result.append(NSAttributedString(string: "✦ " + out.text, attributes: [
                .font: italicFont, .foregroundColor: out.kind == .error ? theme.error : theme.system, .paragraphStyle: para,
            ]))
        case .server:
            for run in out.line.runs {
                result.append(NSAttributedString(string: run.text, attributes: attributes(run, para)))
            }
        }
        result.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: para]))
        return result
    }

    func attributes(_ run: StyledRun, _ para: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        let s = run.style
        var attrs: [NSAttributedString.Key: Any] = [.paragraphStyle: para]
        var f = font
        if s.bold { f = boldFont }
        if s.italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
        attrs[.font] = f
        var fg = theme.color(s.foreground, isForeground: true, bold: s.bold, boldIsBright: boldIsBright) ?? theme.foreground
        var bg = theme.color(s.background, isForeground: false, bold: false, boldIsBright: false)
        if s.inverse {
            let oldFG = fg
            fg = bg ?? theme.background
            bg = oldFG
        }
        if s.faint { fg = fg.withAlphaComponent(0.6) }
        if s.hidden { fg = bg ?? theme.background }
        attrs[.foregroundColor] = fg
        if let bg { attrs[.backgroundColor] = bg }
        if s.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if s.strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = run.link, let url = URL(string: link) {
            attrs[.link] = url
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.cursor] = NSCursor.pointingHand
        }
        return attrs
    }

    func render(_ line: StyledLine) -> NSAttributedString {
        let para = NSParagraphStyle.default
        let r = NSMutableAttributedString()
        for run in line.runs { r.append(NSAttributedString(string: run.text, attributes: attributes(run, para))) }
        return r
    }
}
