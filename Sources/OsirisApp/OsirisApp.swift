import AppKit
import SwiftUI
import OsirisCore

@main
struct OsirisMUApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        Window("OsirisMU", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(settings)
                .frame(minWidth: 820, minHeight: 520)
                .task { model.startup() }
        }
        .commands { OsirisCommands(model: model) }

        Settings {
            SettingsView()
                .environmentObject(settings)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // When run with `swift run`, become a normal app with a Dock icon and menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let count = MainActor.assumeIsolated { AppModel.shared.connectedCount }
        guard count > 0, MainActor.assumeIsolated({ AppSettings.shared.confirmDisconnectOnQuit }) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Quit and disconnect from 1 world?" : "Quit and disconnect from \(count) worlds?"
        alert.informativeText = "Open logs are saved first."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            for s in AppModel.shared.sessions.values { s.stopLog(); s.disconnect() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct OsirisCommands: Commands {
    @ObservedObject var model: AppModel
    @FocusedValue(\.activeSession) private var session

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New World…") { model.newWorld() }
                .keyboardShortcut("n")
        }
        CommandMenu("World") {
            Button("Connect") {
                if let id = model.selection { model.open(id, connect: true) }
            }
            .keyboardShortcut("r")
            .disabled(model.selection == nil)
            Button("Disconnect") { session?.disconnect() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(session?.isConnected != true)
            Button("Close World") { if let id = model.selection { model.close(id) } }
                .keyboardShortcut("w", modifiers: [.command, .option])
                .disabled(session == nil)
            Divider()
            Button(session?.isLogging == true ? "Stop Logging" : "Start Logging") {
                guard let session else { return }
                if session.isLogging { session.stopLog() } else { session.startLog() }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(session == nil)
            Button("Clear Output") { session?.main.clear() }
                .keyboardShortcut("k")
                .disabled(session == nil)
            Divider()
            Button("Edit World…") { if let id = model.selection { model.edit(id) } }
                .keyboardShortcut(",", modifiers: [.command, .option])
                .disabled(model.selection == nil)
            Divider()
            Button("Next World") { model.cycle(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Previous World") { model.cycle(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            ForEach(0..<9, id: \.self) { i in
                Button("Go to World \(i + 1)") { model.select(index: i) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @SwiftUI.State private var fonts: [String] = []

    var body: some View {
        TabView {
            Form {
                Picker("Theme", selection: $settings.themeID) {
                    ForEach(Theme.all) { t in
                        HStack {
                            ThemeSwatch(theme: t)
                            Text(t.name)
                        }
                        .tag(t.id)
                    }
                }
                Picker("Font", selection: $settings.fontName) {
                    Text("System Monospaced").tag("")
                    ForEach(fonts, id: \.self) { Text($0).tag($0) }
                }
                Stepper("Size: \(Int(settings.fontSize)) pt", value: $settings.fontSize, in: 8...32)
                Toggle("Show bold text in bright colors", isOn: $settings.boldIsBright)
                Toggle("Show timestamps", isOn: $settings.showTimestamps)
                ThemePreview()
            }
            .formStyle(.grouped)
            .tabItem { Label("Appearance", systemImage: "paintpalette") }

            Form {
                Toggle("Connect to auto-connect worlds when OsirisMU opens", isOn: $settings.openAutoConnectWorlds)
                Toggle("Only notify when I'm not looking at that world", isOn: $settings.notifyInBackground)
                Toggle("Ask before quitting while connected", isOn: $settings.confirmDisconnectOnQuit)
                LabeledContent("Settings folder") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.worldsFile]) }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 520, height: 440)
        .onAppear { fonts = AppSettings.monospacedFontNames }
    }
}

private struct ThemeSwatch: View {
    let theme: Theme
    var body: some View {
        HStack(spacing: 1) {
            ForEach(1..<7, id: \.self) { i in
                Rectangle().fill(Color(nsColor: theme.ansi[i])).frame(width: 6, height: 10)
            }
        }
        .padding(2)
        .background(Color(nsColor: theme.background))
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

private struct ThemePreview: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        let r = settings.renderer
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Self.lines.indices, id: \.self) { i in
                Text(r.swiftUI(Self.lines[i]))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: settings.theme.background))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    static let lines: [StyledLine] = {
        var parser = ANSIParser()
        let sample = [
            "\u{1B}[1;36mThe Grand Hall\u{1B}[0m",
            "Torchlight flickers over \u{1B}[33mbrass\u{1B}[0m and \u{1B}[32mivy\u{1B}[0m.",
            "\u{1B}[35m<Public>\u{1B}[0m Ann says, \"\u{1B}[1mhello!\u{1B}[0m\"",
            "\u{1B}[31mWarning:\u{1B}[0m the \u{1B}[38;5;208mforge\u{1B}[0m is hot.",
        ]
        return sample.map { parser.parse($0) }
    }()
}
