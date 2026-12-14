import Foundation

/// A color as the server or a rule asked for it. The app maps these to real colors
/// through the active theme, so "ANSI red" can look different in each theme.
public enum TermColor: Hashable, Codable, Sendable {
    case `default`
    /// One of the 16 standard ANSI colors (0-7 normal, 8-15 bright).
    case ansi(UInt8)
    /// An xterm 256-color palette entry (16-255).
    case palette(UInt8)
    /// A 24-bit truecolor value.
    case rgb(UInt8, UInt8, UInt8)

    /// Parses `#rrggbb` or `rrggbb`.
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self = .rgb(UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF))
    }

    /// The color as RGB, using the standard xterm palette for ANSI and palette colors.
    /// Returns nil for `.default`, which the theme decides.
    public var rgbValue: (UInt8, UInt8, UInt8)? {
        switch self {
        case .default: return nil
        case .rgb(let r, let g, let b): return (r, g, b)
        case .ansi(let n): return TermColor.xtermRGB(Int(n))
        case .palette(let n): return TermColor.xtermRGB(Int(n))
        }
    }

    public var hexString: String? {
        guard let (r, g, b) = rgbValue else { return nil }
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    static let base16: [(UInt8, UInt8, UInt8)] = [
        (0, 0, 0), (205, 49, 49), (13, 188, 121), (229, 229, 16),
        (36, 114, 200), (188, 63, 188), (17, 168, 205), (229, 229, 229),
        (102, 102, 102), (241, 76, 76), (35, 209, 139), (245, 245, 67),
        (59, 142, 234), (214, 112, 214), (41, 184, 219), (255, 255, 255),
    ]

    public static func xtermRGB(_ n: Int) -> (UInt8, UInt8, UInt8) {
        if n < 16 { return base16[max(0, n)] }
        if n < 232 {
            let i = n - 16
            let steps: [UInt8] = [0, 95, 135, 175, 215, 255]
            return (steps[i / 36], steps[(i / 6) % 6], steps[i % 6])
        }
        let g = UInt8(8 + (min(n, 255) - 232) * 10)
        return (g, g, g)
    }
}

/// Text attributes for one run of text.
public struct TextStyle: Hashable, Codable, Sendable {
    public var foreground: TermColor = .default
    public var background: TermColor = .default
    public var bold = false
    public var faint = false
    public var italic = false
    public var underline = false
    public var blink = false
    public var inverse = false
    public var strikethrough = false
    public var hidden = false

    public init() {}

    public static let plain = TextStyle()
}

/// A run of text sharing one style.
public struct StyledRun: Hashable, Sendable {
    public var text: String
    public var style: TextStyle
    /// Set for runs that came from an OSC 8 hyperlink or a detected URL.
    public var link: String?

    public init(text: String, style: TextStyle, link: String? = nil) {
        self.text = text
        self.style = style
        self.link = link
    }
}

/// One line of output split into styled runs.
public struct StyledLine: Hashable, Sendable {
    public var runs: [StyledRun]

    public init(runs: [StyledRun] = []) { self.runs = runs }

    public init(plain: String, style: TextStyle = .plain) {
        runs = plain.isEmpty ? [] : [StyledRun(text: plain, style: style)]
    }

    public var text: String { runs.map(\.text).joined() }

    public var isEmpty: Bool { runs.allSatisfy { $0.text.isEmpty } }

    /// Applies `transform` to the style of every character within `range`
    /// (measured in UTF-16 offsets of `text`, to match NSRegularExpression).
    public mutating func restyle(utf16Range range: NSRange, _ transform: (inout TextStyle) -> Void) {
        guard range.length > 0 else { return }
        var result: [StyledRun] = []
        var offset = 0
        for run in runs {
            let len = run.text.utf16.count
            let runRange = NSRange(location: offset, length: len)
            let overlap = NSIntersectionRange(runRange, range)
            if overlap.length == 0 {
                result.append(run)
            } else {
                let u = Array(run.text.utf16)
                let a = overlap.location - offset
                let b = a + overlap.length
                func piece(_ lo: Int, _ hi: Int) -> String { String(decoding: u[lo..<hi], as: UTF16.self) }
                if a > 0 { result.append(StyledRun(text: piece(0, a), style: run.style, link: run.link)) }
                var s = run.style
                transform(&s)
                result.append(StyledRun(text: piece(a, b), style: s, link: run.link))
                if b < len { result.append(StyledRun(text: piece(b, len), style: run.style, link: run.link)) }
            }
            offset += len
        }
        runs = result
    }

    /// Prepends plain text, for example a timestamp or spawn prefix.
    public mutating func prepend(_ text: String, style: TextStyle = .plain) {
        runs.insert(StyledRun(text: text, style: style), at: 0)
    }
}
