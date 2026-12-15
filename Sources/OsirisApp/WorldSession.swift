import AppKit
import AVFoundation
import UserNotifications
import OsirisCore

/// One open world: its connection, protocol engine, output panes and log.
@MainActor
final class WorldSession: ObservableObject, Identifiable {
    enum Status: Equatable {
        case disconnected, connecting, connected, failed(String)

        var label: String {
            switch self {
            case .disconnected: return "Disconnected"
            case .connecting: return "Connecting…"
            case .connected: return "Connected"
            case .failed: return "Connection failed"
            }
        }
    }

    let id: UUID
    @Published private(set) var world: World
    @Published private(set) var status: Status = .disconnected
    @Published private(set) var echoAllowed = true
    @Published private(set) var compressed = false
    @Published private(set) var logURL: URL?
    @Published var gmcp: [String: String] = [:]
    @Published var msdp: [String: MSDPValue] = [:]
    @Published var pendingEdits: [MCPEditRequest] = []
    @Published var spawnPanes: [OutputPane] = []
    /// True while this world is the one on screen.
    var isVisible = false {
        didSet { if isVisible { main.markSeen() } }
    }

    let main: OutputPane
    let engine: SessionEngine
    var history = InputHistory()

    private let connection = Connection()
    private var log: LogWriter?
    private var flushTimer: Timer?
    private var keepAliveTimer: Timer?
    private var settings: AppSettings { .shared }
    private var userDisconnected = false
    private static let speech = AVSpeechSynthesizer()

    init(world: World, shared: SharedVariables) {
        self.id = world.id
        self.world = world
        self.main = OutputPane(name: "Main", maxLines: world.scrollbackLines)
        self.engine = SessionEngine(world: world, shared: shared)
        engine.password = Keychain.password(for: world.id)
        rebuildSpawnPanes()
        connection.onStatus = { [weak self] in self?.connectionStatus($0) }
        connection.onData = { [weak self] in self?.received($0) }
    }

    // MARK: Settings

    func worldChanged(_ newWorld: World) {
        world = newWorld
        engine.update(world: newWorld)
        engine.password = Keychain.password(for: newWorld.id)
        rebuildSpawnPanes()
    }

    private func rebuildSpawnPanes() {
        var panes: [OutputPane] = []
        for cfg in world.spawns {
            if let existing = spawnPanes.first(where: { $0.name == cfg.name }) {
                panes.append(existing)
            } else {
                panes.append(OutputPane(name: cfg.name, maxLines: cfg.maxLines))
            }
        }
        // Spawns created on the fly by triggers stay until closed.
        for p in spawnPanes where !panes.contains(where: { $0 === p }) && p.scrollback.lines.count > 0 {
            panes.append(p)
        }
        spawnPanes = panes
    }

    func pane(named name: String) -> OutputPane {
        if let p = spawnPanes.first(where: { $0.name == name }) { return p }
        let p = OutputPane(name: name, maxLines: 5000)
        spawnPanes.append(p)
        return p
    }

    func closeSpawn(_ pane: OutputPane) {
        spawnPanes.removeAll { $0 === pane }
    }

    func rerender() {
        let r = settings.renderer
        main.rerender(r)
        spawnPanes.forEach { $0.rerender(r) }
    }

    // MARK: Connection

    var isConnected: Bool { status == .connected }

    func connect() {
        guard status != .connecting else { return }
        userDisconnected = false
        engine.isTLS = world.useTLS
        status = .connecting
        let target = world.normalized
        guard !target.host.isEmpty else {
            status = .failed("No host name")
            apply(engine.systemMessage("This world has no host name. Edit the world to add one.", isError: true))
            return
        }
        apply(engine.systemMessage("Connecting to \(target.host):\(target.port)…"))
        connection.open(host: target.host, port: target.port, tls: world.useTLS, allowUntrusted: world.allowUntrustedCertificate)
    }

    func disconnect() {
        userDisconnected = true
        connection.close()
    }

    private func connectionStatus(_ s: Connection.Status) {
        switch s {
        case .idle, .closed:
            if status == .connected || status == .connecting {
                status = .disconnected
                apply(engine.didDisconnect(reason: userDisconnected ? nil : "the server closed the connection."))
                stopTimers()
                stopLog()
                if !userDisconnected { notify(title: world.displayName, body: "Disconnected.") }
            }
        case .connecting:
            status = .connecting
        case .connected:
            status = .connected
            apply(engine.didConnect())
            startTimers()
        case .failed(let message):
            let wasConnected = status == .connected
            status = .failed(message)
            if wasConnected {
                apply(engine.didDisconnect(reason: message))
                stopLog()
            } else {
                apply(engine.systemMessage(message, isError: true))
            }
            stopTimers()
        }
    }

    private func startTimers() {
        stopTimers()
        if world.keepAlive {
            keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
                Task { @MainActor in self.map { $0.apply($0.engine.keepAlive()) } }
            }
        }
    }

    private func stopTimers() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        flushTimer?.invalidate()
        flushTimer = nil
    }

    private func received(_ data: Data) {
        apply(engine.receive(data))
        // If a line stays unfinished briefly, it's probably a prompt. Show it.
        flushTimer?.invalidate()
        flushTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            Task { @MainActor in self.map { $0.apply($0.engine.flushPartialLine()) } }
        }
    }

    // MARK: Input

    func submit(_ text: String, spawn: String? = nil) {
        history.add(text)
        apply(engine.submit(text, spawn: spawn))
    }

    func runMacro(_ macro: KeyMacro) {
        apply(engine.submit(macro.command))
    }

    func saveEdit(_ request: MCPEditRequest, content: String) {
        apply(engine.saveEdit(request, content: content))
        pendingEdits.removeAll { $0.id == request.id }
    }

    func discardEdit(_ request: MCPEditRequest) {
        pendingEdits.removeAll { $0.id == request.id }
    }

    // MARK: Events from the engine

    func apply(_ events: [SessionEvent]) {
        var mainLines: [OutputLine] = []
        var spawnLines: [String: [OutputLine]] = [:]
        func flushOutput() {
            let r = settings.renderer
            if !mainLines.isEmpty { main.append(mainLines, renderer: r); mainLines = [] }
            for (name, lines) in spawnLines { pane(named: name).append(lines, renderer: r) }
            spawnLines = [:]
        }
        for event in events {
            switch event {
            case .send(let data):
                connection.send(data)
            case .output(let line):
                if line.showInMain { mainLines.append(line) }
                for s in line.spawns { spawnLines[s, default: []].append(line) }
                log?.append(line)
            case .prompt(let p):
                flushOutput()
                main.prompt = p
            case .localEchoAllowed(let allowed):
                echoAllowed = allowed
            case .gmcp(let pkg, let json):
                gmcp[pkg] = json
            case .msdp(let name, let value):
                msdp[name] = value
            case .notify(let title, let body):
                notify(title: title, body: body)
            case .sound(let name):
                if name.isEmpty { NSSound.beep() } else { (NSSound(named: NSSound.Name(name)) ?? NSSound(named: "Glass"))?.play() }
            case .beep:
                NSSound.beep()
            case .speak(let text):
                Self.speech.speak(AVSpeechUtterance(string: text))
            case .requestAttention:
                NSApp.requestUserAttention(.informationalRequest)
            case .clear(let spawn):
                flushOutput()
                if let spawn { pane(named: spawn).clear() } else { main.clear() }
            case .runLater(let delay, let command, let spawn):
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    self.apply(self.engine.submit(command, spawn: spawn))
                }
            case .connectRequested:
                flushOutput()
                if isConnected { disconnect() }
                connect()
            case .disconnectRequested:
                disconnect()
            case .log(let start):
                flushOutput()
                if start { startLog() } else { stopLog() }
            case .mcpEdit(let request):
                pendingEdits.append(request)
            case .compression(let on):
                compressed = on
            }
        }
        flushOutput()
        if isVisible && NSApp.isActive { main.markSeen() }
    }

    // MARK: Logging

    var isLogging: Bool { log != nil }

    func startLog() {
        guard log == nil else { return }
        let dir = world.logging.directory.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? AppPaths.defaultLogs
        do {
            let writer = try LogWriter(directory: dir, worldName: world.displayName,
                                       format: world.logging.format, timestamps: world.logging.timestamps)
            log = writer
            logURL = writer.url
            apply(engine.systemMessage("Logging to \(writer.url.lastPathComponent)"))
        } catch {
            apply(engine.systemMessage("Couldn't start a log in \(dir.path): \(error.localizedDescription)", isError: true))
        }
    }

    func stopLog() {
        guard let log else { return }
        log.close()
        self.log = nil
        apply(engine.systemMessage("Log saved: \(log.url.lastPathComponent)"))
    }

    // MARK: Notifications

    func notify(title: String, body: String) {
        guard !(NSApp.isActive && isVisible) || !settings.notifyInBackground else { return }
        Notifier.post(title: title, body: body)
    }
}

/// Posts notifications through Notification Center when running as a real app bundle.
enum Notifier {
    static var available: Bool { Bundle.main.bundleIdentifier != nil }

    static func requestPermission() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard available else {
            NSApp.requestUserAttention(.informationalRequest)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// Command history with up/down navigation, like a shell.
struct InputHistory {
    private(set) var entries: [String] = []
    private var index: Int?
    private var draft = ""
    var limit = 500

    mutating func add(_ text: String) {
        index = nil
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if entries.last != text { entries.append(text) }
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    mutating func previous(current: String) -> String? {
        guard !entries.isEmpty else { return nil }
        if index == nil { draft = current; index = entries.count }
        guard let i = index, i > 0 else { return nil }
        index = i - 1
        return entries[i - 1]
    }

    mutating func next() -> String? {
        guard let i = index else { return nil }
        if i + 1 < entries.count {
            index = i + 1
            return entries[i + 1]
        }
        index = nil
        return draft
    }

    /// Finds the newest entry starting with `prefix`, for tab completion of past commands.
    func latest(startingWith prefix: String) -> String? {
        entries.last { $0.hasPrefix(prefix) && $0 != prefix }
    }
}
