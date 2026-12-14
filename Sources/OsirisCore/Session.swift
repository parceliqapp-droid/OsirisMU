import Foundation

/// One line ready to show, after colors, highlights, spawns and triggers.
public struct OutputLine: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Text from the game.
        case server
        /// The user's own command, echoed locally.
        case echo
        /// A message from the client itself, like "Connected."
        case system
        case error
    }

    public var id: UInt64
    public var line: StyledLine
    public var timestamp: Date
    public var kind: Kind
    /// Names of the spawns this line goes to.
    public var spawns: [String]
    public var showInMain: Bool
    /// False when a trigger kept the line out of logs.
    public var logged: Bool
    public var highlighted: Bool
    /// True for a prompt the server marked with GA/EOR.
    public var isPrompt: Bool

    public var text: String { line.text }
}

/// Everything the session asks the app to do.
public enum SessionEvent: Sendable {
    /// Bytes to write to the network connection.
    case send(Data)
    case output(OutputLine)
    /// An unfinished line (usually a prompt) to show under the output. nil clears it.
    case prompt(StyledLine?)
    /// false means the server is hiding what you type (a password prompt).
    case localEchoAllowed(Bool)
    case gmcp(package: String, json: String)
    case msdp(variable: String, value: MSDPValue)
    case notify(title: String, body: String)
    case sound(String)
    case beep
    case speak(String)
    case requestAttention
    /// Clear a spawn's output, or the main output when nil.
    case clear(spawn: String?)
    /// Run this input after a delay (from `/wait`).
    case runLater(TimeInterval, String, spawn: String?)
    case connectRequested
    case disconnectRequested
    case log(start: Bool)
    case mcpEdit(MCPEditRequest)
    case compression(Bool)
}

/// Variables shared by every world, like Atlantis's `temp.*`.
public final class SharedVariables: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]
    public init() {}
    public subscript(key: String) -> String? {
        get { lock.lock(); defer { lock.unlock() }; return storage[key] }
        set { lock.lock(); storage[key] = newValue; lock.unlock() }
    }
    public var all: [String: String] { lock.lock(); defer { lock.unlock() }; return storage }
}

/// The protocol and rules engine for one connection. It has no networking or UI:
/// the app feeds it bytes and input, and carries out the events it returns.
public final class SessionEngine {
    public private(set) var world: World
    /// The character's password, from the Keychain. Used only by the login template.
    public var password: String?
    public var terminalSize: (cols: Int, rows: Int) = (100, 40)
    public var isTLS = false
    public let shared: SharedVariables
    public private(set) var connectedAt: Date?
    public private(set) var serverEchoesInput = false
    public private(set) var compressionActive = false
    public static let clientName = "OsirisMU"
    public static let clientVersion = "0.1.0"

    private var parser = TelnetParser()
    private var inflater: Inflater?
    private var ansi = ANSIParser()
    private var mcp = MCPHandler()
    private var pendingBytes: [UInt8] = []
    private var promptShown = false
    private var nextLineID: UInt64 = 1
    private var worldTemp: [String: String] = [:]
    private var acceptedRemote: Set<UInt8> = []   // server WILL, we said DO
    private var enabledLocal: Set<UInt8> = []     // we said WILL
    private var ttypeCycle = 0
    private var events: [SessionEvent] = []

    private var highlights: [(Highlight, CompiledPattern)] = []
    private var triggers: [(Trigger, CompiledPattern)] = []
    private var aliases: [(Alias, CompiledPattern)] = []
    private var spawns: [(SpawnConfig, [CompiledPattern], [CompiledPattern])] = []

    public init(world: World, shared: SharedVariables = SharedVariables()) {
        self.world = world
        self.shared = shared
        compileRules()
    }

    /// Call after the user edits the world's settings.
    public func update(world: World) {
        self.world = world
        compileRules()
    }

    private func compileRules() {
        highlights = world.highlights.filter(\.enabled).compactMap { h in h.pattern.compile().map { (h, $0) } }
        triggers = world.triggers.filter(\.enabled).compactMap { t in t.pattern.compile().map { (t, $0) } }
        aliases = world.aliases.filter(\.enabled).compactMap { a in a.pattern.compile().map { (a, $0) } }
        spawns = world.spawns.map { s in
            (s, s.patterns.compactMap { $0.compile() }, s.exceptions.compactMap { $0.compile() })
        }
    }

    // MARK: Connection lifecycle

    public func didConnect(at date: Date = Date()) -> [SessionEvent] {
        resetProtocolState()
        connectedAt = date
        emitSystem("Connected to \(world.host):\(world.port)\(isTLS ? " (secure)" : "").")
        if !world.loginTemplate.isEmpty, !world.character.isEmpty {
            for line in expand(world.loginTemplate, context: baseContext(cause: "statechange")).components(separatedBy: "\n") {
                sendLine(line)
            }
        }
        if world.logging.autoLog { events.append(.log(start: true)) }
        return drain()
    }

    public func didDisconnect(reason: String? = nil) -> [SessionEvent] {
        if !pendingBytes.isEmpty { processLine(pendingBytes, isPrompt: false); pendingBytes = [] }
        connectedAt = nil
        if promptShown { events.append(.prompt(nil)); promptShown = false }
        emitSystem(reason.map { "Disconnected: \($0)" } ?? "Disconnected.")
        if serverEchoesInput { serverEchoesInput = false; events.append(.localEchoAllowed(true)) }
        return drain()
    }

    private func resetProtocolState() {
        parser = TelnetParser()
        inflater = nil
        compressionActive = false
        ansi.reset()
        mcp.reset()
        pendingBytes = []
        acceptedRemote = []
        enabledLocal = []
        ttypeCycle = 0
        serverEchoesInput = false
        worldTemp = [:]
    }

    // MARK: Incoming data

    public func receive(_ data: Data) -> [SessionEvent] {
        var bytes = [UInt8](data)
        if let inflater {
            do {
                let (out, leftover) = try inflater.inflate(bytes)
                process(out)
                if inflater.finished {
                    self.inflater = nil
                    compressionActive = false
                    events.append(.compression(false))
                    bytes = leftover
                } else {
                    return drain()
                }
            } catch {
                self.inflater = nil
                compressionActive = false
                events.append(.compression(false))
                emitError("The server's compressed data was corrupt. Reconnecting may help.")
                events.append(.disconnectRequested)
                return drain()
            }
        }
        process(bytes)
        return drain()
    }

    /// Call when no data has arrived for a moment. Shows an unfinished line as a prompt.
    public func flushPartialLine() -> [SessionEvent] {
        guard !pendingBytes.isEmpty else { return [] }
        var copy = ansi
        let text = decode(pendingBytes)
        if text.hasPrefix("#$#") { return [] }
        let styled = copy.parse(text)
        promptShown = true
        return [.prompt(styled)]
    }

    private func process(_ bytes: [UInt8]) {
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            i += 1
            guard let token = parser.feed(b) else { continue }
            switch token {
            case .data(let d):
                if d == 0x0A {
                    processLine(pendingBytes, isPrompt: false)
                    pendingBytes = []
                } else if d == 0x07 {
                    events.append(.beep)
                } else if d != 0x0D && d != 0x00 {
                    pendingBytes.append(d)
                }
            case .command(let c):
                if c == Telnet.GA || c == Telnet.EOR, !pendingBytes.isEmpty {
                    processLine(pendingBytes, isPrompt: true)
                    pendingBytes = []
                }
            case .negotiate(let verb, let opt):
                handleNegotiation(verb, opt)
            case .subnegotiation(let opt, let payload):
                if opt == Telnet.Option.compress2.rawValue {
                    // Everything after this is compressed.
                    guard let inf = Inflater() else { continue }
                    inflater = inf
                    compressionActive = true
                    events.append(.compression(true))
                    let rest = Array(bytes[i...])
                    do {
                        let (out, leftover) = try inf.inflate(rest)
                        process(out)
                        if inf.finished {
                            inflater = nil
                            compressionActive = false
                            events.append(.compression(false))
                            process(leftover)
                        }
                    } catch {
                        inflater = nil
                        compressionActive = false
                        emitError("The server's compressed data was corrupt.")
                        events.append(.disconnectRequested)
                    }
                    return
                }
                handleSubnegotiation(opt, payload)
            }
        }
    }

    // MARK: Telnet negotiation

    private func supportsRemote(_ opt: UInt8) -> Bool {
        switch Telnet.Option(rawValue: opt) {
        case .echo, .sga, .eor, .compress2, .gmcp, .msdp, .binary: return true
        default: return false
        }
    }

    private func supportsLocal(_ opt: UInt8) -> Bool {
        switch Telnet.Option(rawValue: opt) {
        case .ttype, .naws, .charset, .binary: return true
        default: return false
        }
    }

    private func handleNegotiation(_ verb: UInt8, _ opt: UInt8) {
        switch verb {
        case Telnet.WILL:
            if supportsRemote(opt) {
                if !acceptedRemote.contains(opt) {
                    acceptedRemote.insert(opt)
                    send(Telnet.negotiation(Telnet.DO, opt))
                    remoteEnabled(opt)
                }
            } else {
                send(Telnet.negotiation(Telnet.DONT, opt))
            }
        case Telnet.WONT:
            if acceptedRemote.remove(opt) != nil {
                send(Telnet.negotiation(Telnet.DONT, opt))
                if opt == Telnet.Option.echo.rawValue, serverEchoesInput {
                    serverEchoesInput = false
                    events.append(.localEchoAllowed(true))
                }
            }
        case Telnet.DO:
            if supportsLocal(opt) {
                if !enabledLocal.contains(opt) {
                    enabledLocal.insert(opt)
                    send(Telnet.negotiation(Telnet.WILL, opt))
                }
                if opt == Telnet.Option.naws.rawValue { sendNAWS() }
            } else {
                send(Telnet.negotiation(Telnet.WONT, opt))
            }
        case Telnet.DONT:
            if enabledLocal.remove(opt) != nil {
                send(Telnet.negotiation(Telnet.WONT, opt))
            }
        default: break
        }
    }

    private func remoteEnabled(_ opt: UInt8) {
        switch Telnet.Option(rawValue: opt) {
        case .echo:
            serverEchoesInput = true
            events.append(.localEchoAllowed(false))
        case .gmcp:
            let hello = #"{"client":"\#(Self.clientName)","version":"\#(Self.clientVersion)"}"#
            send(Telnet.subnegotiation(opt, Array("Core.Hello \(hello)".utf8)))
            let supports = #"["Char 1","Char.Skills 1","Char.Items 1","Room 1","Comm.Channel 1"]"#
            send(Telnet.subnegotiation(opt, Array("Core.Supports.Set \(supports)".utf8)))
        default: break
        }
    }

    private func handleSubnegotiation(_ opt: UInt8, _ payload: [UInt8]) {
        switch Telnet.Option(rawValue: opt) {
        case .ttype:
            // SEND = 1. MTTS: client name, then terminal type, then "MTTS <bits>", repeating the last.
            guard payload.first == 1 else { return }
            let names = [Self.clientName.uppercased(), "XTERM-256COLOR", "MTTS \(mttsBits)"]
            let name = names[min(ttypeCycle, names.count - 1)]
            ttypeCycle += 1
            send(Telnet.subnegotiation(opt, [0] + Array(name.utf8)))
        case .charset:
            // REQUEST = 1, then a separator and a list of charsets.
            guard payload.first == 1, payload.count > 2 else { return }
            let sep = payload[1]
            let names = payload[2...].split(separator: sep).map { String(decoding: $0, as: UTF8.self) }
            let wanted = world.encoding.rawValue.uppercased()
            if let match = names.first(where: { $0.uppercased() == wanted || ($0.uppercased() == "UTF8" && wanted == "UTF-8") }) {
                send(Telnet.subnegotiation(opt, [2] + Array(match.utf8)))  // ACCEPTED
            } else {
                send(Telnet.subnegotiation(opt, [3]))  // REJECTED
            }
        case .gmcp:
            let (pkg, json) = GMCP.parse(payload)
            events.append(.gmcp(package: pkg, json: json))
        case .msdp:
            for (name, value) in MSDP.parse(payload) {
                events.append(.msdp(variable: name, value: value))
            }
        default:
            break
        }
    }

    /// MTTS capability flags: ANSI, UTF-8, 256 colors, truecolor, and SSL when secure.
    var mttsBits: Int {
        var bits = 1 | 8 | 256
        if world.encoding == .utf8 { bits |= 4 }
        if isTLS { bits |= 2048 }
        return bits
    }

    public func resize(cols: Int, rows: Int) -> [SessionEvent] {
        terminalSize = (max(1, cols), max(1, rows))
        if enabledLocal.contains(Telnet.Option.naws.rawValue) { sendNAWS() }
        return drain()
    }

    private func sendNAWS() {
        let w = UInt16(min(terminalSize.cols, 65535)), h = UInt16(min(terminalSize.rows, 65535))
        send(Telnet.subnegotiation(Telnet.Option.naws.rawValue,
                                   [UInt8(w >> 8), UInt8(w & 0xFF), UInt8(h >> 8), UInt8(h & 0xFF)]))
    }

    /// Bytes for a keep-alive that servers ignore.
    public func keepAlive() -> [SessionEvent] {
        [.send(Data([Telnet.IAC, Telnet.NOP]))]
    }

    public func sendGMCP(package: String, json: String) -> [SessionEvent] {
        guard acceptedRemote.contains(Telnet.Option.gmcp.rawValue) else { return [] }
        let body = json.isEmpty ? package : "\(package) \(json)"
        return [.send(Telnet.subnegotiation(Telnet.Option.gmcp.rawValue, Array(body.utf8)))]
    }

    public func sendMSDP(variable: String, value: String) -> [SessionEvent] {
        guard acceptedRemote.contains(Telnet.Option.msdp.rawValue) else { return [] }
        return [.send(Telnet.subnegotiation(Telnet.Option.msdp.rawValue, MSDP.encode(variable, value)))]
    }

    // MARK: Line processing

    private func decode(_ bytes: [UInt8]) -> String {
        if world.encoding == .utf8 { return String(decoding: bytes, as: UTF8.self) }
        return String(bytes: bytes, encoding: world.encoding.encoding) ?? String(decoding: bytes, as: UTF8.self)
    }

    private func processLine(_ bytes: [UInt8], isPrompt: Bool) {
        if promptShown {
            events.append(.prompt(nil))
            promptShown = false
        }
        var text = decode(bytes)

        switch mcp.handle(line: text, enabled: world.mcpEnabled) {
        case .handled(let lines, let edit):
            lines.forEach { sendLine($0) }
            if let edit { events.append(.mcpEdit(edit)) }
            return
        case .quoted(let rest):
            text = rest
        case .notMCP:
            break
        }

        var styled = ansi.parse(text)
        LinkDetector.linkify(&styled)
        let plain = styled.text

        var output = OutputLine(id: nextLineID, line: styled, timestamp: Date(), kind: .server,
                                spawns: [], showInMain: true, logged: true, highlighted: false, isPrompt: isPrompt)
        nextLineID += 1

        // Highlights
        for (h, cp) in highlights {
            let matches = cp.allMatches(in: plain)
            guard !matches.isEmpty else { continue }
            output.highlighted = true
            if h.scope == .line {
                output.line.restyle(utf16Range: NSRange(location: 0, length: (plain as NSString).length)) { h.style.apply(to: &$0) }
            } else {
                for m in matches { output.line.restyle(utf16Range: m.range) { h.style.apply(to: &$0) } }
            }
            if h.notify { events.append(.notify(title: world.displayName, body: plain)) }
        }

        // Spawns
        var inMain = true
        for (config, patterns, exceptions) in spawns {
            guard patterns.contains(where: { $0.matches(plain) }),
                  !exceptions.contains(where: { $0.matches(plain) }) else { continue }
            output.spawns.append(config.name)
            if !config.alsoShowInMain { inMain = false }
        }
        output.showInMain = inMain

        // Triggers
        var gagged = false
        for (t, cp) in triggers {
            guard let m = cp.firstMatch(in: plain) else { continue }
            var ctx = baseContext(cause: "line")
            ctx.captures = m.captures
            ctx.values["event.line"] = plain
            ctx.values["event.highlighted"] = output.highlighted ? "yes" : "no"
            for action in t.actions {
                switch action {
                case .gag: gagged = true
                case .gagLog: output.logged = false
                case .send(let template):
                    for l in expand(template, context: ctx).components(separatedBy: "\n") { sendLine(l) }
                case .copyToSpawn(let name):
                    if !output.spawns.contains(name) { output.spawns.append(name) }
                case .notify(let template):
                    events.append(.notify(title: world.displayName, body: template.isEmpty ? plain : expand(template, context: ctx)))
                case .sound(let name): events.append(.sound(name))
                case .beep: events.append(.beep)
                case .speak(let template): events.append(.speak(template.isEmpty ? plain : expand(template, context: ctx)))
                case .setVariable(let name, let value): setVariable(name, expand(value, context: ctx))
                case .requestAttention: events.append(.requestAttention)
                }
            }
            if t.stopAfterMatch { break }
        }
        if gagged {
            output.showInMain = false
            output.spawns = []
        }
        events.append(.output(output))
    }

    // MARK: Variables

    func baseContext(cause: String) -> VariableContext {
        var v: [String: String] = [
            "application.version": Self.clientVersion,
            "world.name": world.displayName,
            "world.character": world.character,
            "world.game": world.name,
            "world.password": password ?? "",
            "world.connected": connectedAt.map { String(Int(Date().timeIntervalSince($0))) } ?? "-1",
            "event.cause": cause,
        ]
        for (k, val) in world.userVariables { v["userconf.\(k)"] = val }
        for (k, val) in worldTemp { v["worldtemp.\(k)"] = val }
        for (k, val) in shared.all { v["temp.\(k)"] = val }
        return VariableContext(values: v)
    }

    private func expand(_ template: String, context: VariableContext) -> String {
        context.expand(template)
    }

    private func setVariable(_ name: String, _ value: String) {
        if name.hasPrefix("worldtemp.") {
            worldTemp[String(name.dropFirst(10))] = value
        } else if name.hasPrefix("temp.") {
            shared[String(name.dropFirst(5))] = value
        } else if name.hasPrefix("userconf.") {
            world.userVariables[String(name.dropFirst(9))] = value
        } else {
            worldTemp[name] = value
        }
    }

    public func variable(_ name: String) -> String? {
        baseContext(cause: "query").value(for: name)
    }

    // MARK: Input

    /// Handles what the user typed, in the main window or in a spawn.
    public func submit(_ input: String, spawn: String? = nil) -> [SessionEvent] {
        let lines = input.components(separatedBy: "\n")
        for line in lines { handleInput(line, spawn: spawn, depth: 0) }
        return drain()
    }

    private func handleInput(_ rawLine: String, spawn: String?, depth: Int) {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        guard depth < 10 else {
            emitError("Alias loop stopped: aliases called each other more than 10 times.")
            return
        }
        if line.hasPrefix("//") {
            sendUserLine(String(line.dropFirst()), spawn: spawn)
            return
        }
        if line.hasPrefix("/"), runCommand(line, spawn: spawn, depth: depth) {
            return
        }
        for (alias, cp) in aliases {
            guard let m = cp.firstMatch(in: line), m.range.location == 0,
                  m.range.length == (line as NSString).length else { continue }
            var ctx = baseContext(cause: "command")
            ctx.captures = m.captures
            ctx.rest = line.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            ctx.values["event.command"] = line
            for expanded in expand(alias.expansion, context: ctx).components(separatedBy: "\n") {
                handleInput(expanded, spawn: spawn, depth: depth + 1)
            }
            return
        }
        if line.hasPrefix("/") && depth == 0 {
            let name = line.dropFirst().split(separator: " ").first.map(String.init) ?? ""
            emitError("Unknown command /\(name). Type /help for a list, or start with // to send a slash to the game.")
            return
        }
        sendUserLine(line, spawn: spawn)
    }

    private func sendUserLine(_ line: String, spawn: String?) {
        var toSend = line
        if let spawn, let cfg = world.spawns.first(where: { $0.name == spawn }), !cfg.prefix.isEmpty {
            toSend = cfg.prefix + line
        }
        if world.localEcho && !serverEchoesInput {
            let echo = OutputLine(id: nextLineID, line: StyledLine(plain: toSend), timestamp: Date(), kind: .echo,
                                  spawns: spawn.map { [$0] } ?? [], showInMain: spawn == nil,
                                  logged: true, highlighted: false, isPrompt: false)
            nextLineID += 1
            events.append(.output(echo))
        }
        sendLine(toSend)
    }

    private func sendLine(_ line: String) {
        let data = line.data(using: world.encoding.encoding, allowLossyConversion: true) ?? Data(line.utf8)
        send(Telnet.escape(data) + Data([0x0D, 0x0A]))
    }

    /// Sends text exactly as given, skipping aliases and commands.
    public func sendRaw(_ text: String) -> [SessionEvent] {
        for l in text.components(separatedBy: "\n") { sendLine(l) }
        return drain()
    }

    public func saveEdit(_ request: MCPEditRequest, content: String) -> [SessionEvent] {
        mcp.saveLines(for: request, content: content).forEach { sendLine($0) }
        emitSystem("Sent \(request.name) back to the game.")
        return drain()
    }

    public static let commandHelp: [(String, String)] = [
        ("/help", "List client commands."),
        ("/clear", "Clear this window's output."),
        ("/connect", "Connect, or reconnect, to this world."),
        ("/disconnect", "Close the connection."),
        ("/log start | stop", "Start or stop logging this world."),
        ("/wait <seconds> <command>", "Run a command after a delay."),
        ("/echo <text>", "Show text locally without sending it."),
        ("/raw <text>", "Send text without running aliases."),
        ("/set <name> <value>", "Set a variable (temp.x, worldtemp.x, or userconf.x)."),
        ("/vars", "List variables."),
        ("/gmcp <Package> [json]", "Send a GMCP message."),
        ("//text", "Send text that starts with a slash."),
    ]

    /// Runs a built-in `/command`. Returns false if there's no such command.
    private func runCommand(_ line: String, spawn: String?, depth: Int) -> Bool {
        let parts = line.dropFirst().split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let name = parts.first?.lowercased() else { return false }
        let arg = parts.count > 1 ? String(parts[1]) : ""
        switch name {
        case "help":
            emitSystem("Client commands:")
            for (cmd, desc) in Self.commandHelp { emitSystem("  \(cmd.padding(toLength: 28, withPad: " ", startingAt: 0))\(desc)") }
        case "clear", "cls":
            events.append(.clear(spawn: spawn))
        case "connect", "reconnect":
            events.append(.connectRequested)
        case "disconnect", "dc":
            events.append(.disconnectRequested)
        case "log":
            events.append(.log(start: arg.lowercased() != "stop"))
        case "wait":
            let p = arg.split(separator: " ", maxSplits: 1)
            guard let first = p.first, let secs = Double(first), p.count == 2 else {
                emitError("Usage: /wait <seconds> <command>")
                return true
            }
            events.append(.runLater(secs, String(p[1]), spawn: spawn))
        case "echo":
            emitSystem(expand(arg, context: baseContext(cause: "command")), spawn: spawn)
        case "raw":
            sendLine(arg)
        case "set":
            let p = arg.split(separator: " ", maxSplits: 1)
            guard let key = p.first else { emitError("Usage: /set <name> <value>"); return true }
            setVariable(String(key), p.count > 1 ? String(p[1]) : "")
        case "vars":
            let ctx = baseContext(cause: "command")
            for k in ctx.values.keys.sorted() where k != "world.password" {
                emitSystem("  \(k) = \(ctx.values[k]!)")
            }
        case "gmcp":
            let p = arg.split(separator: " ", maxSplits: 1)
            guard let pkg = p.first else { emitError("Usage: /gmcp <Package> [json]"); return true }
            let ev = sendGMCP(package: String(pkg), json: p.count > 1 ? String(p[1]) : "")
            if ev.isEmpty { emitError("This server hasn't turned on GMCP.") }
            events += ev
        default:
            return false
        }
        return true
    }

    // MARK: Helpers

    private func send(_ data: Data) { events.append(.send(data)) }

    private func emitSystem(_ text: String, spawn: String? = nil) {
        emit(text, kind: .system, spawn: spawn)
    }

    private func emitError(_ text: String) { emit(text, kind: .error, spawn: nil) }

    private func emit(_ text: String, kind: OutputLine.Kind, spawn: String?) {
        let line = OutputLine(id: nextLineID, line: StyledLine(plain: text), timestamp: Date(), kind: kind,
                              spawns: spawn.map { [$0] } ?? [], showInMain: spawn == nil,
                              logged: true, highlighted: false, isPrompt: false)
        nextLineID += 1
        events.append(.output(line))
    }

    /// Adds a client message to the output, for example from the app.
    public func systemMessage(_ text: String, isError: Bool = false) -> [SessionEvent] {
        emit(text, kind: isError ? .error : .system, spawn: nil)
        return drain()
    }

    private func drain() -> [SessionEvent] {
        defer { events = [] }
        return events
    }
}
