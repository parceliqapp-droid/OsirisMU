import Foundation

/// The kind of game server. It changes a few defaults, such as the login command
/// and whether MOO's MCP protocol is offered.
public enum GameKind: String, Codable, CaseIterable, Sendable {
    case mush = "MUSH"
    case mud = "MUD"
    case moo = "MOO"
    case other = "Other"

    public var defaultLoginTemplate: String {
        switch self {
        case .mush, .moo: return "connect %{world.character} %{world.password}"
        case .mud, .other: return "%{world.character}\n%{world.password}"
        }
    }
}

/// A style applied by a highlight rule.
public struct HighlightStyle: Hashable, Codable, Sendable {
    public var foreground: TermColor?
    public var background: TermColor?
    public var bold: Bool = false
    public var italic: Bool = false
    public var underline: Bool = false

    public init(foreground: TermColor? = nil, background: TermColor? = nil,
                bold: Bool = false, italic: Bool = false, underline: Bool = false) {
        self.foreground = foreground
        self.background = background
        self.bold = bold
        self.italic = italic
        self.underline = underline
    }

    func apply(to style: inout TextStyle) {
        if let foreground { style.foreground = foreground }
        if let background { style.background = background }
        if bold { style.bold = true }
        if italic { style.italic = true }
        if underline { style.underline = true }
    }
}

public struct Highlight: Identifiable, Hashable, Codable, Sendable {
    public enum Scope: String, Codable, CaseIterable, Sendable {
        case match = "Matching text"
        case line = "Whole line"
    }

    public var id = UUID()
    public var enabled = true
    public var pattern: Pattern
    public var style: HighlightStyle
    public var scope: Scope = .match
    /// Also post a notification when this highlight fires while the app is in the background.
    public var notify = false

    public init(pattern: Pattern, style: HighlightStyle, scope: Scope = .match, notify: Bool = false) {
        self.pattern = pattern
        self.style = style
        self.scope = scope
        self.notify = notify
    }
}

/// An alias turns a short command into one or more commands.
/// `pattern` is matched against the whole input line. In the expansion,
/// `$1`...`$9` are the wildcard captures, `$*` is everything after the first word,
/// and `%{...}` variables are expanded.
public struct Alias: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var enabled = true
    public var pattern: Pattern
    public var expansion: String

    public init(pattern: Pattern, expansion: String) {
        self.pattern = pattern
        self.expansion = expansion
    }

    /// A convenience for the common "word plus arguments" alias, like `tt` → `think $*`.
    public init(command: String, expansion: String) {
        self.pattern = Pattern("\(command) *", kind: .wildcard)
        self.expansion = expansion
    }
}

/// Something a trigger does when its pattern matches a line.
public enum TriggerAction: Hashable, Codable, Sendable {
    /// Hide the line from the screen.
    case gag
    /// Keep the line out of logs.
    case gagLog
    /// Send text to the game. Supports `$1`... and `%{...}` variables. Lines are sent separately.
    case send(String)
    /// Copy the line into a spawn (by name).
    case copyToSpawn(String)
    /// Post a system notification. Empty text means "use the line".
    case notify(String)
    /// Play a system sound by name. Empty means the default alert sound.
    case sound(String)
    case beep
    /// Speak text aloud. Empty means "speak the line".
    case speak(String)
    /// Set a variable: `temp.x`, `worldtemp.x` or `userconf.x`.
    case setVariable(String, String)
    /// Bounce the Dock icon or flash the tab until the user looks.
    case requestAttention
}

public struct Trigger: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var enabled = true
    public var pattern: Pattern
    public var actions: [TriggerAction]
    /// When true, later triggers aren't checked once this one matches.
    public var stopAfterMatch = false

    public init(name: String, pattern: Pattern, actions: [TriggerAction], stopAfterMatch: Bool = false) {
        self.name = name
        self.pattern = pattern
        self.actions = actions
        self.stopAfterMatch = stopAfterMatch
    }
}

/// A spawn is a separate output pane that collects lines matching its patterns,
/// such as a channel, pages or combat. Typing into a spawn adds its prefix.
public struct SpawnConfig: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var patterns: [Pattern]
    /// Lines matching an exception stay out of the spawn even if a pattern matches.
    public var exceptions: [Pattern] = []
    /// Text put before commands typed in this spawn, like `+pub `.
    public var prefix: String = ""
    public var maxLines: Int = 5000
    /// Show matching lines in the main window too.
    public var alsoShowInMain = false

    public init(name: String, patterns: [Pattern], exceptions: [Pattern] = [], prefix: String = "",
                maxLines: Int = 5000, alsoShowInMain: Bool = false) {
        self.name = name
        self.patterns = patterns
        self.exceptions = exceptions
        self.prefix = prefix
        self.maxLines = maxLines
        self.alsoShowInMain = alsoShowInMain
    }
}

/// A key that sends a command, like keypad 8 for "north" or F1 for "+who".
public struct KeyMacro: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var enabled = true
    /// The key as shown to the user, like "F1", "Keypad 8" or "⌥⌘K". The app builds
    /// the same string from key presses to find a match.
    public var key: String
    /// Input to run, as if typed. Aliases and /commands work here.
    public var command: String

    public init(key: String, command: String) {
        self.key = key
        self.command = command
    }
}

public struct LogSettings: Hashable, Codable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case plain = "Plain text"
        case html = "HTML (keeps colors)"
    }

    /// Start a log automatically on connect.
    public var autoLog = false
    public var format: Format = .html
    /// Folder for logs. nil means the app's default folder.
    public var directory: String?
    public var timestamps = true

    public init() {}
}

/// A game and, optionally, a character on it.
public struct World: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var host: String
    public var port: Int
    public var useTLS = false
    /// Accept self-signed or expired certificates, which many MUSHes use.
    public var allowUntrustedCertificate = false
    public var kind: GameKind = .mush
    public var character: String = ""
    /// What's sent after connecting. Empty disables auto-login.
    /// The password comes from the Keychain, never from this file.
    public var loginTemplate: String = ""
    public var autoConnect = false
    public var encoding: TextEncodingName = .utf8
    public var localEcho = true
    public var scrollbackLines = 20000
    public var keepAlive = true
    /// Offer MOO's MCP protocol to the server.
    public var mcpEnabled = true
    public var website: String = ""
    public var notes: String = ""

    public var highlights: [Highlight] = []
    public var aliases: [Alias] = []
    public var triggers: [Trigger] = []
    public var spawns: [SpawnConfig] = []
    public var macros: [KeyMacro] = []
    public var logging = LogSettings()
    /// The user's own variables, readable as `%{userconf.name}`.
    public var userVariables: [String: String] = [:]

    public init(name: String, host: String, port: Int, kind: GameKind = .mush, character: String = "") {
        self.name = name
        self.host = host
        self.port = port
        self.kind = kind
        self.character = character
        self.loginTemplate = character.isEmpty ? "" : kind.defaultLoginTemplate
    }

    /// Cleans up a host name typed or pasted by the user: trims spaces and tabs, and removes
    /// a scheme ("telnet://"), user info, a path, or a trailing ":port". Returns the host and
    /// the port, if one was included.
    public static func cleanHost(_ raw: String) -> (host: String, port: Int?) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<slash]) }
        var port: Int?
        // host:port, but leave bare IPv6 addresses alone.
        if s.filter({ $0 == ":" }).count == 1, let colon = s.lastIndex(of: ":") {
            port = Int(s[s.index(after: colon)...])
            s = String(s[..<colon])
        }
        s = s.filter { !$0.isWhitespace }
        if s.hasPrefix("[") && s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
        return (s, port)
    }

    /// The world with its host cleaned up (see `cleanHost`).
    public var normalized: World {
        var w = self
        let (h, p) = World.cleanHost(host)
        w.host = h
        if let p, (1...65535).contains(p) { w.port = p }
        w.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        w.character = character.trimmingCharacters(in: .whitespacesAndNewlines)
        return w
    }

    /// Like Atlantis: "Character@Game", or just the game name.
    public var displayName: String {
        character.isEmpty ? name : "\(character)@\(name)"
    }
}

public enum TextEncodingName: String, Codable, CaseIterable, Sendable {
    case utf8 = "UTF-8"
    case latin1 = "ISO-8859-1"
    case windows1252 = "Windows-1252"
    case ascii = "ASCII"

    public var encoding: String.Encoding {
        switch self {
        case .utf8: return .utf8
        case .latin1: return .isoLatin1
        case .windows1252: return .windowsCP1252
        case .ascii: return .ascii
        }
    }
}

// Decoding fills in defaults for any missing key, so settings files from older
// versions keep loading after new options are added.
extension World {
    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, useTLS, allowUntrustedCertificate, kind, character, loginTemplate, autoConnect, encoding
        case localEcho, scrollbackLines, keepAlive, mcpEnabled, website, notes
        case highlights, aliases, triggers, spawns, macros, logging, userVariables
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        self.init(name: v(.name, "Untitled"), host: v(.host, ""), port: v(.port, 23))
        id = v(.id, UUID())
        useTLS = v(.useTLS, false)
        allowUntrustedCertificate = v(.allowUntrustedCertificate, false)
        kind = v(.kind, .mush)
        character = v(.character, "")
        loginTemplate = v(.loginTemplate, "")
        autoConnect = v(.autoConnect, false)
        encoding = v(.encoding, .utf8)
        localEcho = v(.localEcho, true)
        scrollbackLines = v(.scrollbackLines, 20000)
        keepAlive = v(.keepAlive, true)
        mcpEnabled = v(.mcpEnabled, true)
        website = v(.website, "")
        notes = v(.notes, "")
        highlights = v(.highlights, [])
        aliases = v(.aliases, [])
        triggers = v(.triggers, [])
        spawns = v(.spawns, [])
        macros = v(.macros, [])
        logging = v(.logging, LogSettings())
        userVariables = v(.userVariables, [:])
    }
}
