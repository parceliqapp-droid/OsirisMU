import Foundation

/// Turns text containing ANSI/xterm escape sequences into styled runs.
///
/// The parser keeps its current style between calls, because servers often set a
/// color on one line and reset it several lines later.
public struct ANSIParser: Sendable {
    public private(set) var style = TextStyle()
    private var link: String?

    public init() {}

    public mutating func reset() {
        style = TextStyle()
        link = nil
    }

    /// Parses one line (without its line ending).
    public mutating func parse(_ input: String) -> StyledLine {
        var runs: [StyledRun] = []
        var buffer = ""
        func flush() {
            if !buffer.isEmpty {
                if let last = runs.last, last.style == style, last.link == link {
                    runs[runs.count - 1].text += buffer
                } else {
                    runs.append(StyledRun(text: buffer, style: style, link: link))
                }
                buffer = ""
            }
        }

        let scalars = Array(input.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == "\u{1B}" {
                guard i + 1 < scalars.count else { i += 1; continue }
                let next = scalars[i + 1]
                if next == "[" {
                    // CSI: parameters then a final byte in 0x40...0x7E
                    var j = i + 2
                    var params = ""
                    while j < scalars.count, !(0x40...0x7E).contains(scalars[j].value) {
                        params.unicodeScalars.append(scalars[j])
                        j += 1
                    }
                    if j < scalars.count {
                        if scalars[j] == "m" {
                            flush()
                            applySGR(params)
                        }
                        i = j + 1
                    } else {
                        i = scalars.count
                    }
                    continue
                } else if next == "]" {
                    // OSC: ends with BEL or ESC backslash
                    var j = i + 2
                    var body = ""
                    while j < scalars.count {
                        if scalars[j] == "\u{07}" { j += 1; break }
                        if scalars[j] == "\u{1B}", j + 1 < scalars.count, scalars[j + 1] == "\\" { j += 2; break }
                        body.unicodeScalars.append(scalars[j])
                        j += 1
                    }
                    if let newLink = Self.oscLink(body) {
                        flush()
                        link = newLink.isEmpty ? nil : newLink
                    }
                    i = j
                    continue
                } else {
                    // Two-character escape we don't use.
                    i += 2
                    continue
                }
            }
            if c == "\t" || c.value >= 0x20 && c.value != 0x7F && !(0x80...0x9F).contains(c.value) {
                buffer.unicodeScalars.append(c)
            }
            i += 1
        }
        flush()
        return StyledLine(runs: runs)
    }

    /// For OSC 8 (hyperlinks), returns the link target, or "" when the link ends.
    private static func oscLink(_ body: String) -> String? {
        guard body.hasPrefix("8;") else { return nil }
        let parts = body.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
        return parts.count == 3 ? String(parts[2]) : ""
    }

    private mutating func applySGR(_ paramString: String) {
        if paramString.isEmpty {
            style = TextStyle()
            return
        }
        // Split on ';'. Colon sub-parameters (38:2::r:g:b) are kept together in one item.
        let items = paramString.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        var idx = 0
        func next() -> Int? {
            guard idx < items.count else { return nil }
            defer { idx += 1 }
            return Int(items[idx]) ?? 0
        }
        while idx < items.count {
            let item = items[idx]
            if item.contains(":") {
                idx += 1
                let sub = item.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
                guard let code = sub.first else { continue }
                if code == 38 || code == 48 || code == 58 {
                    var color: TermColor?
                    if sub.count >= 3, sub[1] == 5 {
                        color = TermColor.fromIndex(sub[2])
                    } else if sub.count >= 5, sub[1] == 2 {
                        // 38:2:r:g:b or 38:2:colorspace:r:g:b
                        let rgb = sub.count >= 6 ? Array(sub[3...5]) : Array(sub[2...4])
                        color = .rgb(clamp(rgb[0]), clamp(rgb[1]), clamp(rgb[2]))
                    }
                    if let color {
                        if code == 38 { style.foreground = color } else if code == 48 { style.background = color }
                    }
                } else if code == 4 {
                    style.underline = (sub.count < 2 || sub[1] != 0)
                }
                continue
            }
            guard let code = next() else { break }
            switch code {
            case 0: style = TextStyle()
            case 1: style.bold = true
            case 2: style.faint = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 5, 6: style.blink = true
            case 7: style.inverse = true
            case 8: style.hidden = true
            case 9: style.strikethrough = true
            case 21, 22: style.bold = false; style.faint = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 25: style.blink = false
            case 27: style.inverse = false
            case 28: style.hidden = false
            case 29: style.strikethrough = false
            case 30...37: style.foreground = .ansi(UInt8(code - 30))
            case 39: style.foreground = .default
            case 40...47: style.background = .ansi(UInt8(code - 40))
            case 49: style.background = .default
            case 90...97: style.foreground = .ansi(UInt8(code - 90 + 8))
            case 100...107: style.background = .ansi(UInt8(code - 100 + 8))
            case 38, 48, 58:
                guard let mode = next() else { break }
                var color: TermColor?
                if mode == 5, let n = next() {
                    color = TermColor.fromIndex(n)
                } else if mode == 2, let r = next(), let g = next(), let b = next() {
                    color = .rgb(clamp(r), clamp(g), clamp(b))
                }
                if let color {
                    if code == 38 { style.foreground = color } else if code == 48 { style.background = color }
                }
            default: break
            }
        }
    }

    private func clamp(_ v: Int) -> UInt8 { UInt8(max(0, min(255, v))) }
}

extension TermColor {
    static func fromIndex(_ n: Int) -> TermColor {
        let v = UInt8(max(0, min(255, n)))
        return v < 16 ? .ansi(v) : .palette(v)
    }
}

/// Finds web links in plain text and marks them on a styled line.
public enum LinkDetector {
    private static let regex = try! NSRegularExpression(
        pattern: #"\b(?:https?://|www\.)[^\s<>"'()\[\]{}]+[^\s<>"'()\[\]{}.,;:!?]"#,
        options: [.caseInsensitive])

    public static func linkify(_ line: inout StyledLine) {
        let text = line.text
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return }
        // Split runs at match boundaries, then attach link targets.
        for m in matches {
            var url = ns.substring(with: m.range)
            if url.lowercased().hasPrefix("www.") { url = "https://" + url }
            line.restyle(utf16Range: m.range) { _ in }
            var offset = 0
            for i in line.runs.indices {
                let len = line.runs[i].text.utf16.count
                let r = NSRange(location: offset, length: len)
                if NSIntersectionRange(r, m.range).length == len, len > 0, line.runs[i].link == nil {
                    line.runs[i].link = url
                }
                offset += len
            }
        }
    }
}
