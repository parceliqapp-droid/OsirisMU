import AppKit
import SwiftUI
import OsirisCore

/// Settings for one world, in tabs: connection, highlights, triggers, aliases, spawns, keys, logging.
struct WorldEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @SwiftUI.State var world: World
    let isNew: Bool
    @SwiftUI.State private var password = ""
    @SwiftUI.State private var passwordChanged = false
    @SwiftUI.State private var tab = "general"

    init(world: World, isNew: Bool) {
        _world = State(initialValue: world)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                GeneralTab(world: $world, password: $password, passwordChanged: $passwordChanged)
                    .tabItem { Text("Connection") }.tag("general")
                HighlightsTab(items: $world.highlights)
                    .tabItem { Text("Highlights") }.tag("highlights")
                TriggersTab(items: $world.triggers, spawnNames: world.spawns.map(\.name))
                    .tabItem { Text("Triggers") }.tag("triggers")
                AliasesTab(items: $world.aliases)
                    .tabItem { Text("Aliases") }.tag("aliases")
                SpawnsTab(items: $world.spawns)
                    .tabItem { Text("Spawns") }.tag("spawns")
                MacrosTab(items: $world.macros)
                    .tabItem { Text("Keys") }.tag("keys")
                LoggingTab(world: $world)
                    .tabItem { Text("Logging") }.tag("logging")
            }
            .padding()
            Divider()
            HStack {
                if let problem = validationProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
                }
                Spacer()
                Button("Cancel") { model.editingWorld = nil }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add World" : "Save") {
                    model.saveEdited(world, password: passwordChanged ? password : nil)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(validationProblem != nil)
            }
            .padding()
        }
        .frame(minWidth: 760, minHeight: 560)
        .onAppear {
            if !isNew { password = Keychain.password(for: world.id) ?? "" }
        }
    }

    private var validationProblem: String? {
        if world.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the world a name." }
        if world.host.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter the server's host name." }
        if !(1...65535).contains(world.port) { return "The port must be between 1 and 65535." }
        return nil
    }
}

// MARK: - Connection

private struct GeneralTab: View {
    @Binding var world: World
    @Binding var password: String
    @Binding var passwordChanged: Bool

    var body: some View {
        Form {
            Section("Game") {
                TextField("Name", text: $world.name)
                Picker("Type", selection: $world.kind) {
                    ForEach(GameKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Host", text: $world.host, prompt: Text("game.example.com"))
                TextField("Port", value: $world.port, format: .number.grouping(.never))
                Toggle("Use a secure connection (TLS)", isOn: $world.useTLS)
                if world.useTLS {
                    Toggle("Accept self-signed certificates", isOn: $world.allowUntrustedCertificate)
                }
                TextField("Website", text: $world.website, prompt: Text("Optional"))
            }
            Section("Character") {
                TextField("Character", text: $world.character, prompt: Text("Optional"))
                SecureField("Password", text: $password, prompt: Text("Saved in your Keychain"))
                    .onChange(of: password) { _, _ in passwordChanged = true }
                TextField("Login command", text: $world.loginTemplate, prompt: Text(world.kind.defaultLoginTemplate), axis: .vertical)
                    .lineLimit(1...3)
                HStack {
                    Text("Use %{world.character} and %{world.password}. One command per line. Leave empty to log in yourself.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Default") { world.loginTemplate = world.kind.defaultLoginTemplate }
                        .controlSize(.small)
                }
                Toggle("Connect when OsirisMU opens", isOn: $world.autoConnect)
            }
            Section("Behavior") {
                Picker("Text encoding", selection: $world.encoding) {
                    ForEach(TextEncodingName.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show what I type in the output", isOn: $world.localEcho)
                Toggle("Keep the connection alive when idle", isOn: $world.keepAlive)
                Toggle("Use MCP (MOO editing and data)", isOn: $world.mcpEnabled)
                Stepper("Scrollback: \(world.scrollbackLines.formatted()) lines", value: $world.scrollbackLines, in: 1000...200000, step: 5000)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Shared rule editing pieces

/// A list on the left, an editor for the selected item on the right.
private struct RuleListEditor<Item: Identifiable & Hashable, Row: View, Detail: View>: View where Item.ID == UUID {
    @Binding var items: [Item]
    var emptyText: String
    var makeNew: () -> Item
    @ViewBuilder var row: (Item) -> Row
    @ViewBuilder var detail: (Binding<Item>) -> Detail
    @SwiftUI.State private var selection: UUID?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(items) { item in row(item).tag(item.id) }
                        .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                }
                HStack(spacing: 0) {
                    Button { let n = makeNew(); items.append(n); selection = n.id } label: {
                        Image(systemName: "plus").frame(width: 24, height: 20)
                    }
                    Button {
                        if let s = selection { items.removeAll { $0.id == s }; selection = items.first?.id }
                    } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                    .disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .frame(minWidth: 200, idealWidth: 240, maxWidth: 320)
            Group {
                if let idx = items.firstIndex(where: { $0.id == selection }) {
                    detail($items[idx])
                } else {
                    Text(items.isEmpty ? emptyText : "Select an item to edit it.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selection == nil { selection = items.first?.id } }
    }
}

private struct PatternEditor: View {
    var label: String
    @Binding var pattern: Pattern
    var allowedKinds: [Pattern.Kind] = Pattern.Kind.allCases

    var body: some View {
        TextField(label, text: $pattern.text, prompt: Text(prompt))
            .font(.body.monospaced())
        Picker("Match", selection: $pattern.kind) {
            ForEach(allowedKinds, id: \.self) { Text(kindName($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        Toggle("Case sensitive", isOn: $pattern.caseSensitive)
        if pattern.kind == .regex, !pattern.text.isEmpty, let err = Pattern.validate(pattern) {
            Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
        }
        Text(help).font(.caption).foregroundStyle(.secondary)
    }

    private var prompt: String {
        switch pattern.kind {
        case .contains: return "text to find"
        case .wildcard: return "* pages: *"
        case .regex: return #"^(\w+) pages: (.*)$"#
        }
    }

    private var help: String {
        switch pattern.kind {
        case .contains: return "Matches lines containing this text anywhere."
        case .wildcard: return "Matches the whole line. * matches anything and ? one character. Each becomes $1, $2…"
        case .regex: return "A regular expression. Capture groups become $1, $2…"
        }
    }

    private func kindName(_ k: Pattern.Kind) -> String {
        switch k {
        case .contains: return "Contains"
        case .wildcard: return "Wildcard"
        case .regex: return "Regex"
        }
    }
}

/// Edits an optional color: off, or a chosen color.
private struct OptionalColorPicker: View {
    var label: String
    @Binding var color: TermColor?

    var body: some View {
        HStack {
            Toggle(label, isOn: Binding(
                get: { color != nil },
                set: { color = $0 ? (color ?? .rgb(255, 204, 0)) : nil }))
            Spacer()
            if color != nil {
                ColorPicker("", selection: Binding(
                    get: { color.map(Self.swiftUIColor) ?? .yellow },
                    set: { color = Self.termColor($0) }), supportsOpacity: false)
                .labelsHidden()
            }
        }
    }

    static func swiftUIColor(_ c: TermColor) -> Color {
        guard let (r, g, b) = c.rgbValue else { return .primary }
        return Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }

    static func termColor(_ c: Color) -> TermColor {
        let ns = NSColor(c).usingColorSpace(.sRGB) ?? .white
        return .rgb(UInt8(ns.redComponent * 255), UInt8(ns.greenComponent * 255), UInt8(ns.blueComponent * 255))
    }
}

// MARK: - Highlights

private struct HighlightsTab: View {
    @Binding var items: [Highlight]
    var body: some View {
        RuleListEditor(items: $items,
                       emptyText: "Highlights color text you care about, like your name or a friend's.\nClick + to add one.",
                       makeNew: { Highlight(pattern: Pattern(""), style: HighlightStyle(foreground: .rgb(255, 204, 0), bold: true)) },
                       row: { h in
                           HStack {
                               Circle().fill(h.style.foreground.map(OptionalColorPicker.swiftUIColor) ?? .secondary).frame(width: 8, height: 8)
                               Text(h.pattern.text.isEmpty ? "New highlight" : h.pattern.text).lineLimit(1)
                                   .foregroundStyle(h.enabled ? .primary : .secondary)
                           }
                       },
                       detail: { $h in
                           Form {
                               Toggle("Enabled", isOn: $h.enabled)
                               PatternEditor(label: "Pattern", pattern: $h.pattern)
                               Picker("Color", selection: $h.scope) {
                                   ForEach(Highlight.Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                               }
                               OptionalColorPicker(label: "Text color", color: $h.style.foreground)
                               OptionalColorPicker(label: "Background", color: $h.style.background)
                               Toggle("Bold", isOn: $h.style.bold)
                               Toggle("Italic", isOn: $h.style.italic)
                               Toggle("Underline", isOn: $h.style.underline)
                               Toggle("Notify me when this appears and I'm not looking", isOn: $h.notify)
                           }
                           .formStyle(.grouped)
                       })
    }
}

// MARK: - Triggers

/// An editable form of TriggerAction.
private struct ActionDraft: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case gag = "Hide the line"
        case gagLog = "Keep out of logs"
        case send = "Send to game"
        case copyToSpawn = "Copy to spawn"
        case notify = "Notify"
        case sound = "Play sound"
        case beep = "Beep"
        case speak = "Speak"
        case setVariable = "Set variable"
        case requestAttention = "Bounce Dock icon"

        var takesText: Bool { ![.gag, .gagLog, .beep, .requestAttention].contains(self) }
    }

    var id = UUID()
    var kind: Kind
    var text = ""
    var text2 = ""

    init(kind: Kind) { self.kind = kind }

    init(_ a: TriggerAction) {
        switch a {
        case .gag: kind = .gag
        case .gagLog: kind = .gagLog
        case .send(let s): kind = .send; text = s
        case .copyToSpawn(let s): kind = .copyToSpawn; text = s
        case .notify(let s): kind = .notify; text = s
        case .sound(let s): kind = .sound; text = s
        case .beep: kind = .beep
        case .speak(let s): kind = .speak; text = s
        case .setVariable(let n, let v): kind = .setVariable; text = n; text2 = v
        case .requestAttention: kind = .requestAttention
        }
    }

    var action: TriggerAction {
        switch kind {
        case .gag: return .gag
        case .gagLog: return .gagLog
        case .send: return .send(text)
        case .copyToSpawn: return .copyToSpawn(text)
        case .notify: return .notify(text)
        case .sound: return .sound(text)
        case .beep: return .beep
        case .speak: return .speak(text)
        case .setVariable: return .setVariable(text, text2)
        case .requestAttention: return .requestAttention
        }
    }

    var placeholder: String {
        switch kind {
        case .send: return "say Hi, $1!"
        case .copyToSpawn: return "Spawn name"
        case .notify: return "Leave empty to show the line"
        case .sound: return "Glass, Ping, Submarine…"
        case .speak: return "Leave empty to speak the line"
        case .setVariable: return "worldtemp.name"
        default: return ""
        }
    }
}

private struct ActionKindPicker: View {
    @Binding var kind: ActionDraft.Kind
    private static let kinds: [ActionDraft.Kind] = ActionDraft.Kind.allCases

    var body: some View {
        Picker("", selection: $kind) {
            ForEach(Self.kinds, id: \.self) { (k: ActionDraft.Kind) in
                Text(k.rawValue).tag(k)
            }
        }
        .labelsHidden()
        .frame(width: 170)
    }
}

private struct TriggerDetail: View {
    @Binding var trigger: Trigger
    var spawnNames: [String]
    @SwiftUI.State private var drafts: [ActionDraft] = []

    var body: some View {
        Form {
            TextField("Name", text: $trigger.name)
            Toggle("Enabled", isOn: $trigger.enabled)
            PatternEditor(label: "When a line matches", pattern: $trigger.pattern)
            Toggle("Stop checking other triggers after this one matches", isOn: $trigger.stopAfterMatch)
            Section("Then") {
                ForEach($drafts) { $d in
                    HStack(alignment: .firstTextBaseline) {
                        ActionKindPicker(kind: $d.kind)
                        if d.kind.takesText {
                            if d.kind == .copyToSpawn && !spawnNames.isEmpty {
                                Picker("", selection: $d.text) {
                                    ForEach(spawnNames, id: \.self) { Text($0).tag($0) }
                                    if !spawnNames.contains(d.text) { Text(d.text.isEmpty ? "Choose…" : d.text).tag(d.text) }
                                }
                                .labelsHidden()
                            } else {
                                TextField("", text: $d.text, prompt: Text(d.placeholder))
                                    .labelsHidden()
                            }
                            if d.kind == .setVariable {
                                TextField("", text: $d.text2, prompt: Text("value, like $1")).labelsHidden()
                            }
                        } else {
                            Spacer()
                        }
                        Button { drafts.removeAll { $0.id == d.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Menu("Add Action") {
                    ForEach(ActionDraft.Kind.allCases, id: \.self) { k in
                        Button(k.rawValue) { drafts.append(ActionDraft(kind: k)) }
                    }
                }
                .fixedSize()
                Text("In text, $1, $2… are the pattern's captures and %{event.line} is the whole line.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { drafts = trigger.actions.map(ActionDraft.init) }
        .onChange(of: trigger.id) { _, _ in drafts = trigger.actions.map(ActionDraft.init) }
        .onChange(of: drafts) { _, new in trigger.actions = new.map(\.action) }
    }
}

private struct TriggersTab: View {
    @Binding var items: [Trigger]
    var spawnNames: [String]
    var body: some View {
        RuleListEditor(items: $items,
                       emptyText: "Triggers react to lines from the game: hide spam, answer pages, play a sound, notify you…\nClick + to add one.",
                       makeNew: { Trigger(name: "New trigger", pattern: Pattern("", kind: .wildcard), actions: [.notify("")]) },
                       row: { t in Text(t.name).lineLimit(1).foregroundStyle(t.enabled ? .primary : .secondary) },
                       detail: { $t in TriggerDetail(trigger: $t, spawnNames: spawnNames).id(t.id) })
    }
}

// MARK: - Aliases

private struct AliasesTab: View {
    @Binding var items: [Alias]
    var body: some View {
        RuleListEditor(items: $items,
                       emptyText: "Aliases are shortcuts you type, like “tt hello” for “think hello”.\nClick + to add one.",
                       makeNew: { Alias(command: "", expansion: "") },
                       row: { a in
                           Text(a.pattern.text.isEmpty ? "New alias" : a.pattern.text)
                               .font(.body.monospaced()).lineLimit(1)
                               .foregroundStyle(a.enabled ? .primary : .secondary)
                       },
                       detail: { $a in
                           Form {
                               Toggle("Enabled", isOn: $a.enabled)
                               PatternEditor(label: "When I type", pattern: $a.pattern, allowedKinds: [.wildcard, .regex])
                               Section("Send instead") {
                                   TextEditor(text: $a.expansion)
                                       .font(.body.monospaced())
                                       .frame(minHeight: 90)
                                   Text("One command per line. $1, $2… are the wildcards, $* is everything after the first word. Aliases can call other aliases and /commands.")
                                       .font(.caption).foregroundStyle(.secondary)
                               }
                           }
                           .formStyle(.grouped)
                       })
    }
}

// MARK: - Spawns

private struct PatternListEditor: View {
    var title: String
    @Binding var patterns: [Pattern]

    var body: some View {
        Section(title) {
            ForEach(patterns.indices, id: \.self) { i in
                HStack {
                    TextField("", text: Binding(get: { patterns[safe: i]?.text ?? "" },
                                                set: { if patterns.indices.contains(i) { patterns[i].text = $0 } }))
                        .font(.body.monospaced())
                        .labelsHidden()
                    Picker("", selection: Binding(get: { patterns[safe: i]?.kind ?? .contains },
                                                  set: { if patterns.indices.contains(i) { patterns[i].kind = $0 } })) {
                        Text("Contains").tag(Pattern.Kind.contains)
                        Text("Wildcard").tag(Pattern.Kind.wildcard)
                        Text("Regex").tag(Pattern.Kind.regex)
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    Button { patterns.remove(at: i) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            Button("Add Pattern") { patterns.append(Pattern("")) }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

private struct SpawnsTab: View {
    @Binding var items: [SpawnConfig]
    var body: some View {
        RuleListEditor(items: $items,
                       emptyText: "Spawns are extra panes that collect certain lines, such as a channel or pages, so they don't get lost in the main window.\nClick + to add one.",
                       makeNew: { SpawnConfig(name: "New Spawn", patterns: [Pattern("")]) },
                       row: { s in Label(s.name, systemImage: "rectangle.righthalf.inset.filled") },
                       detail: { $s in
                           Form {
                               TextField("Name", text: $s.name)
                               TextField("Typing here sends", text: $s.prefix, prompt: Text("Prefix, like +pub (optional)"))
                               Toggle("Also show these lines in the main window", isOn: $s.alsoShowInMain)
                               Stepper("Keep \(s.maxLines.formatted()) lines", value: $s.maxLines, in: 500...100000, step: 500)
                               PatternListEditor(title: "Lines that go here", patterns: $s.patterns)
                               PatternListEditor(title: "Except lines matching", patterns: $s.exceptions)
                           }
                           .formStyle(.grouped)
                       })
    }
}

// MARK: - Keys

private struct KeyRecorder: NSViewRepresentable {
    @Binding var key: String
    func makeNSView(context: Context) -> RecorderView {
        let v = RecorderView()
        v.onKey = { key = $0 }
        return v
    }
    func updateNSView(_ v: RecorderView, context: Context) {
        v.onKey = { key = $0 }
        v.current = key
    }

    final class RecorderView: NSView {
        var onKey: ((String) -> Void)?
        var current = "" { didSet { needsDisplay = true } }
        private var recording = false { didSet { needsDisplay = true } }
        override var acceptsFirstResponder: Bool { true }
        override var intrinsicContentSize: NSSize { NSSize(width: 180, height: 24) }
        override func mouseDown(with event: NSEvent) { recording = true; window?.makeFirstResponder(self) }
        override func resignFirstResponder() -> Bool { recording = false; return true }
        override func keyDown(with event: NSEvent) {
            guard recording else { return super.keyDown(with: event) }
            if let name = KeyNames.string(for: event) {
                onKey?(name)
                recording = false
            } else {
                NSSound.beep()
            }
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording, let name = KeyNames.string(for: event) else { return false }
            onKey?(name)
            recording = false
            return true
        }
        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            (recording ? NSColor.controlAccentColor.withAlphaComponent(0.15) : NSColor.controlBackgroundColor).setFill()
            path.fill()
            (recording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
            path.stroke()
            let text = recording ? "Press a key…" : (current.isEmpty ? "Click to record" : current)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12),
                                                        .foregroundColor: current.isEmpty || recording ? NSColor.secondaryLabelColor : NSColor.labelColor]
            let size = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}

private struct MacrosTab: View {
    @Binding var items: [KeyMacro]
    var body: some View {
        RuleListEditor(items: $items,
                       emptyText: "Keys send commands with one press, like keypad 8 for “north” or F1 for “+who”.\nClick + to add one.",
                       makeNew: { KeyMacro(key: "", command: "") },
                       row: { m in
                           HStack {
                               Text(m.key.isEmpty ? "No key" : m.key).font(.body.monospaced()).frame(width: 90, alignment: .leading)
                               Text(m.command).lineLimit(1).foregroundStyle(.secondary)
                           }
                       },
                       detail: { $m in
                           Form {
                               Toggle("Enabled", isOn: $m.enabled)
                               LabeledContent("Key") { KeyRecorder(key: $m.key).frame(width: 180, height: 24) }
                               TextField("Command", text: $m.command, prompt: Text("north"), axis: .vertical)
                                   .font(.body.monospaced())
                               Text("Function keys and the number keypad work on their own. Other keys need ⌃, ⌥ or ⌘. Commands can use aliases and /commands.")
                                   .font(.caption).foregroundStyle(.secondary)
                           }
                           .formStyle(.grouped)
                       })
    }
}

// MARK: - Logging

private struct LoggingTab: View {
    @Binding var world: World

    var body: some View {
        Form {
            Toggle("Start a log automatically when I connect", isOn: $world.logging.autoLog)
            Picker("Format", selection: $world.logging.format) {
                ForEach(LogSettings.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Add timestamps", isOn: $world.logging.timestamps)
            LabeledContent("Folder") {
                HStack {
                    Text(world.logging.directory ?? AppPaths.defaultLogs.path)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Button("Choose…") { chooseFolder() }
                    if world.logging.directory != nil {
                        Button("Reset") { world.logging.directory = nil }
                    }
                }
            }
            Text("Triggers can keep lines out of logs with “Keep out of logs”. Type /log start or /log stop at any time.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url { world.logging.directory = url.path }
    }
}
