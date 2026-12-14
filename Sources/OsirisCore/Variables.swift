import Foundation

/// Expands variables in text, using the same `%{name}` syntax as Atlantis.
///
/// - `%{world.name}`, `%{world.character}`, `%{world.game}`, `%{world.connected}`
/// - `%{event.line}`, `%{event.spawn}`, `%{event.cause}`
/// - `%{regexp.0}`...`%{regexp.9}` (also written `$0`...`$9`)
/// - `%{datetime.date}`, `.time`, `.year`, `.month`, `.day`, `.hour`, `.minute`, `.second`,
///   `.weekday`, `.weekdayshort`, `.monthname`, `.monthnameshort`
/// - `%{temp.x}`, `%{worldtemp.x}`, `%{userconf.x}`
/// - `%{name:20}` cuts the value to 20 characters.
public struct VariableContext: Sendable {
    public var values: [String: String] = [:]
    public var captures: [String] = []
    /// Everything after the first word of a command, for `$*` in aliases.
    public var rest: String = ""
    public var now: Date = Date()

    public init(values: [String: String] = [:], captures: [String] = [], rest: String = "", now: Date = Date()) {
        self.values = values
        self.captures = captures
        self.rest = rest
        self.now = now
    }

    public func value(for name: String) -> String? {
        if let v = values[name] { return v }
        if name.hasPrefix("regexp."), let n = Int(name.dropFirst(7)) {
            return n < captures.count ? captures[n] : ""
        }
        if name.hasPrefix("datetime.") {
            return Self.dateValue(String(name.dropFirst(9)), now)
        }
        return nil
    }

    static func dateValue(_ key: String, _ date: Date) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        let formats = [
            "date": "yyyy-MM-dd", "time": "HH:mm:ss", "year": "yyyy", "month": "MM", "day": "dd",
            "hour": "HH", "minute": "mm", "second": "ss", "weekday": "EEEE", "weekdayshort": "EEE",
            "monthname": "MMMM", "monthnameshort": "MMM",
        ]
        guard let fmt = formats[key] else { return nil }
        f.dateFormat = fmt
        return f.string(from: date)
    }

    public func expand(_ template: String) -> String {
        var out = ""
        var chars = Array(template)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "%", i + 1 < chars.count, chars[i + 1] == "{" {
                if let close = chars[(i + 2)...].firstIndex(of: "}") {
                    let body = String(chars[(i + 2)..<close])
                    var name = body
                    var limit: Int?
                    if let colon = body.lastIndex(of: ":"), let n = Int(body[body.index(after: colon)...]) {
                        name = String(body[..<colon])
                        limit = n
                    }
                    var v = value(for: name) ?? ""
                    if let limit, v.count > limit { v = String(v.prefix(limit)) }
                    out += v
                    i = close + 1
                    continue
                }
            }
            if c == "$", i + 1 < chars.count {
                let n = chars[i + 1]
                if n == "*" {
                    out += rest
                    i += 2
                    continue
                }
                if let d = n.wholeNumberValue {
                    out += d < captures.count ? captures[d] : ""
                    i += 2
                    continue
                }
                if n == "$" {
                    out += "$"
                    i += 2
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        chars.removeAll()
        return out
    }
}
