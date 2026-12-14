import Foundation

/// Writes a world's output to a plain-text or HTML log file.
public final class LogWriter {
    public let url: URL
    public let format: LogSettings.Format
    public let timestamps: Bool
    private let handle: FileHandle
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    public init(directory: URL, worldName: String, format: LogSettings.Format, timestamps: Bool, date: Date = Date()) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let safeName = worldName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let ext = format == .html ? "html" : "txt"
        url = directory.appendingPathComponent("\(safeName) \(f.string(from: date)).\(ext)")
        self.format = format
        self.timestamps = timestamps
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        if format == .html {
            write(Self.htmlHeader(title: "\(worldName) — \(f.string(from: date))"))
        }
    }

    deinit { close() }

    private var closed = false

    public func close() {
        guard !closed else { return }
        closed = true
        if format == .html { write("</pre></body></html>\n") }
        try? handle.close()
    }

    public func append(_ line: OutputLine) {
        guard !closed, line.logged else { return }
        let stamp = timestamps ? "[\(Self.timeFormatter.string(from: line.timestamp))] " : ""
        switch format {
        case .plain:
            write(stamp + line.text + "\n")
        case .html:
            var html = stamp.isEmpty ? "" : "<span class=\"ts\">\(Self.escape(stamp))</span>"
            if line.kind == .echo { html += "<span class=\"echo\">" }
            if line.kind == .system || line.kind == .error { html += "<span class=\"sys\">" }
            html += Self.html(for: line.line)
            if line.kind != .server { html += "</span>" }
            write(html + "\n")
        }
    }

    private func write(_ s: String) {
        try? handle.write(contentsOf: Data(s.utf8))
    }

    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    public static func html(for line: StyledLine) -> String {
        var out = ""
        for run in line.runs {
            var css: [String] = []
            var fg = run.style.foreground, bg = run.style.background
            if run.style.inverse { swap(&fg, &bg) }
            if case .ansi(let n) = fg, run.style.bold, n < 8 { fg = .ansi(n + 8) }
            if let hex = fg.hexString { css.append("color:\(hex)") }
            if let hex = bg.hexString { css.append("background:\(hex)") }
            if run.style.bold { css.append("font-weight:bold") }
            if run.style.italic { css.append("font-style:italic") }
            if run.style.underline { css.append("text-decoration:underline") }
            if run.style.strikethrough { css.append("text-decoration:line-through") }
            if run.style.faint { css.append("opacity:0.6") }
            var text = escape(run.text)
            if let link = run.link {
                text = "<a href=\"\(escape(link).replacingOccurrences(of: "\"", with: "&quot;"))\">\(text)</a>"
            }
            out += css.isEmpty ? text : "<span style=\"\(css.joined(separator: ";"))\">\(text)</span>"
        }
        return out
    }

    static func htmlHeader(title: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>
        body { background:#16181d; color:#d6d9e0; margin:0; padding:16px; }
        pre { font: 13px/1.45 ui-monospace, Menlo, monospace; white-space: pre-wrap; margin:0; }
        .ts { color:#6b7280; } .echo { color:#93c5fd; } .sys { color:#a78bfa; font-style:italic; }
        a { color:inherit; }
        </style></head><body><pre>

        """
    }
}

/// A bounded list of output lines with search.
public struct Scrollback: Sendable {
    public private(set) var lines: [OutputLine] = []
    public var maxLines: Int

    public init(maxLines: Int) { self.maxLines = max(100, maxLines) }

    /// Adds a line. Returns how many old lines were dropped from the top.
    @discardableResult
    public mutating func append(_ line: OutputLine) -> Int {
        lines.append(line)
        let over = lines.count - maxLines
        if over > maxLines / 10 {
            lines.removeFirst(over)
            return over
        }
        return 0
    }

    public mutating func clear() { lines.removeAll() }

    /// IDs of lines containing `query`, oldest first.
    public func search(_ query: String, caseSensitive: Bool = false, regex: Bool = false) -> [UInt64] {
        guard !query.isEmpty else { return [] }
        let pattern = Pattern(query, kind: regex ? .regex : .contains, caseSensitive: caseSensitive)
        guard let cp = pattern.compile() else { return [] }
        return lines.filter { cp.matches($0.text) }.map(\.id)
    }
}
