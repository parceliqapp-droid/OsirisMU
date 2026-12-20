import AppKit
import SwiftUI
import OsirisCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: WorldStore
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        NavigationSplitView {
            WorldSidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            if let id = model.selection, let world = store.world(id) {
                if let session = model.session(for: id) {
                    SessionView(session: session)
                        .id(id)
                } else {
                    WorldLanding(world: world)
                }
            } else {
                EmptyLanding()
            }
        }
        .sheet(item: $model.editingWorld) { world in
            WorldEditor(world: world, isNew: model.editingIsNew)
                .environmentObject(model)
        }
        .alert("Saved worlds couldn't be loaded", isPresented: Binding(
            get: { store.loadError != nil }, set: { if !$0 { store.loadError = nil } })) {
            Button("OK") { store.loadError = nil }
        } message: {
            Text(store.loadError ?? "")
        }
        .preferredColorScheme(settings.theme.isDark ? .dark : .light)
    }
}

// MARK: - Sidebar

struct WorldSidebar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: WorldStore
    @SwiftUI.State private var filter = ""

    var filtered: [World] {
        filter.isEmpty ? store.worlds : store.worlds.filter {
            $0.displayName.localizedCaseInsensitiveContains(filter) || $0.host.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        List(selection: $model.selection) {
            let open = filtered.filter { model.session(for: $0.id) != nil }
            let closed = filtered.filter { model.session(for: $0.id) == nil }
            if !open.isEmpty {
                Section("Open") {
                    ForEach(open) { w in WorldRow(world: w).tag(w.id) }
                }
            }
            Section(open.isEmpty ? "Worlds" : "Address Book") {
                ForEach(closed) { w in WorldRow(world: w).tag(w.id) }
                    .onMove { from, to in move(from, to, among: closed) }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $filter, placement: .sidebar, prompt: "Find a world")
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { model.newWorld() } label: { Label("New World", systemImage: "plus") }
                    .buttonStyle(.borderless)
                Spacer()
            }
            .padding(10)
        }
    }

    private func move(_ from: IndexSet, _ to: Int, among subset: [World]) {
        var ids = subset.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        let others = store.worlds.filter { !ids.contains($0.id) }
        store.worlds = others + ids.compactMap { store.world($0) }
    }
}

struct WorldRow: View {
    @EnvironmentObject var model: AppModel
    let world: World

    var body: some View {
        let session = model.session(for: world.id)
        HStack(spacing: 8) {
            WorldStatusDot(session: session)
            VStack(alignment: .leading, spacing: 1) {
                Text(world.displayName)
                    .fontWeight(session != nil ? .semibold : .regular)
                    .lineLimit(1)
                Text("\(world.host):\(String(world.port))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let session { UnseenBadge(pane: session.main) }
        }
        .padding(.vertical, 2)
        .contextMenu {
            if let session {
                if session.isConnected {
                    Button("Disconnect") { session.disconnect() }
                } else {
                    Button("Connect") { session.connect() }
                }
                Button("Close") { model.close(world.id) }
            } else {
                Button("Connect") { model.open(world.id, connect: true) }
                Button("Open Without Connecting") { model.open(world.id, connect: false) }
            }
            Divider()
            Button("Edit World…") { model.edit(world.id) }
            Button("Duplicate") { _ = model.store.duplicate(world.id) }
            Divider()
            Button("Delete…", role: .destructive) { model.delete(world.id) }
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.open(world.id, connect: true) })
    }
}

struct WorldStatusDot: View {
    var session: WorldSession?
    var body: some View {
        if let session {
            StatusDotInner(session: session)
        } else {
            Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 1).frame(width: 8, height: 8)
        }
    }
}

private struct StatusDotInner: View {
    @ObservedObject var session: WorldSession
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .help(session.status.label)
    }
    var color: Color {
        switch session.status {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .disconnected: return .gray
        }
    }
}

struct UnseenBadge: View {
    @ObservedObject var pane: OutputPane
    var body: some View {
        if pane.unseenHighlights > 0 {
            Text("\(pane.unseenHighlights)")
                .font(.caption2.bold())
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(Color.accentColor))
                .foregroundStyle(.white)
        } else if pane.unseen > 0 {
            Circle().fill(Color.accentColor.opacity(0.8)).frame(width: 7, height: 7)
        }
    }
}

// MARK: - Landing pages

struct EmptyLanding: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "globe.americas.fill")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("Welcome to OsirisMU").font(.title.bold())
            Text("Add a world to get started. You'll need its host name and port.")
                .foregroundStyle(.secondary)
            Button("Add a World…") { model.newWorld() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WorldLanding: View {
    @EnvironmentObject var model: AppModel
    let world: World
    var body: some View {
        VStack(spacing: 12) {
            Text(world.displayName).font(.largeTitle.bold())
            Text("\(world.kind.rawValue) · \(world.host):\(String(world.port))\(world.useTLS ? " · secure" : "")")
                .foregroundStyle(.secondary)
            if !world.notes.isEmpty {
                Text(world.notes)
                    .frame(maxWidth: 480, alignment: .leading)
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
            }
            HStack {
                Button("Connect") { model.open(world.id, connect: true) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                Button("Edit…") { model.edit(world.id) }
            }
            .controlSize(.large)
            if !world.website.isEmpty, let url = URL(string: world.website) {
                Link(world.website, destination: url).font(.callout)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Session

struct SessionView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var session: WorldSession
    @SwiftUI.State private var input = ""
    @SwiftUI.State private var inputHeight: CGFloat = 34
    @SwiftUI.State private var showSpawns = true
    @SwiftUI.State private var showInspector = false
    @SwiftUI.State private var focusToken = 0
    @SwiftUI.State private var showNotes = false

    var body: some View {
        let theme = settings.theme
        VStack(spacing: 0) {
            HSplitView {
                VStack(spacing: 0) {
                    OutputTextView(pane: session.main, theme: theme, onTypeKey: forwardKey)
                    PromptLine(pane: session.main, renderer: settings.renderer, theme: theme)
                }
                .frame(minWidth: 320)
                if showSpawns && !session.spawnPanes.isEmpty {
                    SpawnColumn(session: session)
                        .frame(minWidth: 220, idealWidth: 340)
                }
            }
            Divider()
            InputBar(session: session, text: $input, height: $inputHeight, focusToken: focusToken)
        }
        .background(Color(nsColor: theme.background))
        .navigationTitle(session.world.displayName)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .inspector(isPresented: $showInspector) {
            ProtocolInspector(session: session)
                .inspectorColumnWidth(min: 220, ideal: 280, max: 420)
        }
        .sheet(item: Binding(get: { session.pendingEdits.first },
                              set: { if $0 == nil, let first = session.pendingEdits.first { session.discardEdit(first) } })) { req in
            MCPEditorSheet(request: req, session: session)
        }
        .sheet(isPresented: $showNotes) {
            NotesSheet(world: session.world)
                .environmentObject(model)
        }
        .onAppear {
            session.isVisible = true
            session.main.markSeen()
            focusToken += 1
        }
        .onDisappear { session.isVisible = false }
        .focusedSceneValue(\.activeSession, session)
    }

    private var subtitle: String {
        var parts = [session.status.label]
        if session.compressed { parts.append("compressed") }
        if session.isLogging { parts.append("logging") }
        if case .failed(let m) = session.status { return m }
        return parts.joined(separator: " · ")
    }

    private func forwardKey(_ event: NSEvent) {
        input += event.characters ?? ""
        focusToken += 1
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if session.isConnected || session.status == .connecting {
                Button { session.disconnect() } label: { Label("Disconnect", systemImage: "bolt.slash") }
                    .help("Disconnect")
            } else {
                Button { session.connect() } label: { Label("Connect", systemImage: "bolt.fill") }
                    .help("Connect")
            }
            Button {
                if session.isLogging { session.stopLog() } else { session.startLog() }
            } label: {
                Label(session.isLogging ? "Stop Log" : "Start Log",
                      systemImage: session.isLogging ? "record.circle.fill" : "record.circle")
            }
            .help(session.isLogging ? "Stop logging" : "Start logging")
            Button { showNotes = true } label: { Label("Notes", systemImage: "note.text") }
                .help("World notes")
            if !session.spawnPanes.isEmpty {
                Button { withAnimation { showSpawns.toggle() } } label: {
                    Label("Spawns", systemImage: "rectangle.split.2x1")
                }
                .help(showSpawns ? "Hide spawns" : "Show spawns")
            }
            Button { model.edit(session.id) } label: { Label("World Settings", systemImage: "slider.horizontal.3") }
                .help("Edit this world")
            Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                .help("Show game data (GMCP/MSDP)")
        }
    }
}

struct PromptLine: View {
    @ObservedObject var pane: OutputPane
    var renderer: Renderer
    var theme: Theme

    var body: some View {
        if let prompt = pane.prompt, !prompt.isEmpty {
            HStack {
                Text(renderer.swiftUI(prompt))
                    .textSelection(.enabled)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 4)
            .background(Color(nsColor: theme.background))
        }
    }
}

struct InputBar: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var session: WorldSession
    @Binding var text: String
    @Binding var height: CGFloat
    var focusToken: Int
    var spawn: String? = nil
    @SwiftUI.State private var password = ""
    @FocusState private var passwordFocused: Bool

    var body: some View {
        let theme = settings.theme
        Group {
            if session.echoAllowed || spawn != nil {
                InputTextView(text: $text, height: $height, font: settings.font, theme: theme,
                              placeholder: placeholder, actions: actions, focusToken: focusToken)
                    .frame(height: height)
            } else {
                HStack {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    SecureField("Password (hidden by the game)", text: $password)
                        .textFieldStyle(.plain)
                        .font(Font(settings.font as CTFont))
                        .focused($passwordFocused)
                        .onSubmit {
                            session.apply(session.engine.sendRaw(password))
                            password = ""
                        }
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .onAppear { passwordFocused = true }
            }
        }
        .background(Color(nsColor: theme.background).opacity(0.92))
    }

    private var placeholder: String {
        if let spawn {
            let prefix = session.world.spawns.first { $0.name == spawn }?.prefix ?? ""
            return prefix.isEmpty ? "Type in \(spawn)…" : "Sends as “\(prefix)…”"
        }
        switch session.status {
        case .connected: return "Type a command. /help lists client commands."
        case .connecting: return "Connecting…"
        default: return "Not connected. Press ⌘R to connect."
        }
    }

    private var actions: InputActions {
        InputActions(
            submit: { text in session.submit(text, spawn: spawn) },
            historyPrevious: { current in session.history.previous(current: current) },
            historyNext: { session.history.next() },
            complete: { current in WordCompleter.complete(current, session: session) },
            macro: { key in
                guard let m = session.world.macros.first(where: { $0.enabled && $0.key == key }) else { return false }
                session.runMacro(m)
                return true
            })
    }
}

/// Tab completion: finishes the last word from words seen recently in the output,
/// or the whole line from command history.
enum WordCompleter {
    @MainActor
    static func complete(_ text: String, session: WorldSession) -> String? {
        let ns = text as NSString
        let lastSpace = ns.rangeOfCharacter(from: .whitespaces, options: .backwards)
        let start = lastSpace.location == NSNotFound ? 0 : lastSpace.location + 1
        let prefix = ns.substring(from: start)
        if prefix.isEmpty { return nil }
        if start == 0, let h = session.history.latest(startingWith: text) { return h }
        let lower = prefix.lowercased()
        for line in session.main.scrollback.lines.suffix(400).reversed() {
            for word in line.text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "-" && $0 != "'" }).reversed() {
                if word.count > prefix.count, word.lowercased().hasPrefix(lower) {
                    return ns.substring(to: start) + word
                }
            }
        }
        return nil
    }
}

// MARK: - Spawns

struct SpawnColumn: View {
    @ObservedObject var session: WorldSession
    var body: some View {
        VSplitView {
            ForEach(session.spawnPanes) { pane in
                SpawnPaneView(session: session, pane: pane)
                    .frame(minHeight: 120)
            }
        }
    }
}

struct SpawnPaneView: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var session: WorldSession
    @ObservedObject var pane: OutputPane
    @SwiftUI.State private var input = ""
    @SwiftUI.State private var height: CGFloat = 30
    @SwiftUI.State private var focusToken = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(pane.name).font(.callout.weight(.semibold))
                UnseenBadge(pane: pane)
                Spacer()
                Button { pane.clear() } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Clear")
                if !session.world.spawns.contains(where: { $0.name == pane.name }) {
                    Button { session.closeSpawn(pane) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help("Close")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.bar)
            OutputTextView(pane: pane, theme: settings.theme, onTypeKey: { e in
                input += e.characters ?? ""
                focusToken += 1
            })
            .onAppear { pane.markSeen() }
            .onHover { if $0 { pane.markSeen() } }
            Divider()
            InputBar(session: session, text: $input, height: $height, focusToken: focusToken, spawn: pane.name)
        }
    }
}

// MARK: - Inspector, notes, MCP editor

struct ProtocolInspector: View {
    @ObservedObject var session: WorldSession

    var body: some View {
        List {
            Section("Connection") {
                LabeledContent("Status", value: session.status.label)
                LabeledContent("Secure", value: session.world.useTLS ? "Yes" : "No")
                LabeledContent("Compressed", value: session.compressed ? "Yes (MCCP)" : "No")
                if let url = session.logURL, session.isLogging {
                    Button("Show Log in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            Section("GMCP") {
                if session.gmcp.isEmpty {
                    Text("No GMCP data yet.").foregroundStyle(.secondary)
                }
                ForEach(session.gmcp.keys.sorted(), id: \.self) { key in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(key).font(.caption.bold())
                        Text(Self.pretty(session.gmcp[key] ?? ""))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
            Section("MSDP") {
                if session.msdp.isEmpty {
                    Text("No MSDP data yet.").foregroundStyle(.secondary)
                }
                ForEach(session.msdp.keys.sorted(), id: \.self) { key in
                    LabeledContent(key) {
                        Text(session.msdp[key]?.description ?? "").font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
    }

    static func pretty(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              let s = String(data: out, encoding: .utf8) else { return json }
        return s
    }
}

struct NotesSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let world: World
    @SwiftUI.State private var text = ""

    var body: some View {
        VStack(alignment: .leading) {
            Text("Notes for \(world.displayName)").font(.headline)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .frame(minWidth: 480, minHeight: 320)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    var w = world
                    w.notes = text
                    model.store.update(w)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .onAppear { text = world.notes }
    }
}

struct MCPEditorSheet: View {
    let request: MCPEditRequest
    @ObservedObject var session: WorldSession
    @SwiftUI.State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(request.name).font(.headline)
                Text(request.reference).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            TextEditor(text: $text)
                .font(.body.monospaced())
                .frame(minWidth: 600, minHeight: 400)
            HStack {
                Text("Edited in OsirisMU and sent back to the MOO when you save.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Discard") { session.discardEdit(request) }
                Button("Save to Game") { session.saveEdit(request, content: text) }
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding()
        .onAppear { text = request.content }
    }
}

// MARK: - Focused session for menu commands

struct ActiveSessionKey: FocusedValueKey {
    typealias Value = WorldSession
}

extension FocusedValues {
    var activeSession: WorldSession? {
        get { self[ActiveSessionKey.self] }
        set { self[ActiveSessionKey.self] = newValue }
    }
}

extension Renderer {
    /// The same styling as the output view, for SwiftUI text.
    func swiftUI(_ line: StyledLine) -> AttributedString {
        var out = AttributedString()
        for run in line.runs {
            var a = AttributedString(run.text)
            let attrs = attributes(run, NSParagraphStyle.default)
            if let c = attrs[.foregroundColor] as? NSColor { a.foregroundColor = Color(nsColor: c) }
            if let c = attrs[.backgroundColor] as? NSColor { a.backgroundColor = Color(nsColor: c) }
            if let f = attrs[.font] as? NSFont { a.font = Font(f as CTFont) }
            if run.style.underline { a.underlineStyle = .single }
            out += a
        }
        return out
    }
}
