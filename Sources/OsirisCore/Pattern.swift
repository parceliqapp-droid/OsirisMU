import Foundation

/// A text pattern used by highlights, triggers, aliases and spawns.
public struct Pattern: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Plain text found anywhere in the line.
        case contains
        /// Glob style: `*` matches anything, `?` one character. Matches the whole line.
        case wildcard
        /// A full regular expression.
        case regex
    }

    public var text: String
    public var kind: Kind
    public var caseSensitive: Bool

    public init(_ text: String, kind: Kind = .contains, caseSensitive: Bool = false) {
        self.text = text
        self.kind = kind
        self.caseSensitive = caseSensitive
    }

    /// The equivalent regular expression source.
    public var regexSource: String {
        switch kind {
        case .regex:
            return text
        case .contains:
            return NSRegularExpression.escapedPattern(for: text)
        case .wildcard:
            var out = "^"
            for ch in text {
                switch ch {
                case "*": out += "(.*?)"
                case "?": out += "(.)"
                default: out += NSRegularExpression.escapedPattern(for: String(ch))
                }
            }
            return out + "$"
        }
    }

    public func compile() -> CompiledPattern? {
        CompiledPattern(self)
    }
}

/// A pattern turned into a ready-to-run regular expression.
public struct CompiledPattern: @unchecked Sendable {
    public let pattern: Pattern
    let regex: NSRegularExpression

    public init?(_ pattern: Pattern) {
        guard !pattern.text.isEmpty else { return nil }
        var options: NSRegularExpression.Options = []
        if !pattern.caseSensitive { options.insert(.caseInsensitive) }
        guard let r = try? NSRegularExpression(pattern: pattern.regexSource, options: options) else { return nil }
        self.pattern = pattern
        self.regex = r
    }

    public struct Match: Sendable {
        /// Range of the whole match, in UTF-16 offsets.
        public var range: NSRange
        /// Capture 0 is the whole match, then each capture group ("" if it didn't take part).
        public var captures: [String]
    }

    public func firstMatch(in text: String) -> Match? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return Self.makeMatch(m, ns)
    }

    public func allMatches(in text: String) -> [Match] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { Self.makeMatch($0, ns) }
    }

    public func matches(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    private static func makeMatch(_ m: NSTextCheckingResult, _ ns: NSString) -> Match {
        var caps: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            caps.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return Match(range: m.range, captures: caps)
    }
}

public extension Pattern {
    /// Checks a regular expression and returns a readable error, or nil if it's valid.
    static func validate(_ pattern: Pattern) -> String? {
        guard !pattern.text.isEmpty else { return "The pattern is empty." }
        do {
            _ = try NSRegularExpression(pattern: pattern.regexSource)
            return nil
        } catch {
            return "This isn't a valid regular expression."
        }
    }
}
