import AppKit
import Combine
import OsirisCore

/// Ties the address book to the open sessions and tracks which one is on screen.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store = WorldStore()
    let sharedVariables = SharedVariables()
    @Published private(set) var sessions: [UUID: WorldSession] = [:]
    @Published var selection: UUID? {
        didSet { updateVisibility() }
    }
    @Published var editingWorld: World?
    @Published var editingIsNew = false
    private var bag: Set<AnyCancellable> = []

    private init() {
        // Keep open sessions in step with edits made in the address book.
        store.$worlds
            .sink { [weak self] worlds in
                guard let self else { return }
                for w in worlds { self.sessions[w.id]?.worldChanged(w) }
            }
            .store(in: &bag)
        AppSettings.shared.$renderGeneration
            .dropFirst()
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.sessions.values.forEach { $0.rerender() } }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.updateVisibility() }
            .store(in: &bag)
    }

    func startup() {
        Notifier.requestPermission()
        if AppSettings.shared.openAutoConnectWorlds {
            for w in store.worlds where w.autoConnect { open(w.id, connect: true) }
        }
        if selection == nil { selection = store.worlds.first?.id }
        updateDockBadge()
    }

    func session(for id: UUID) -> WorldSession? { sessions[id] }

    /// Opens a world's session (creating it if needed), shows it, and optionally connects.
    @discardableResult
    func open(_ id: UUID, connect: Bool) -> WorldSession? {
        guard let world = store.world(id) else { return nil }
        let session: WorldSession
        if let s = sessions[id] {
            session = s
        } else {
            session = WorldSession(world: world, shared: sharedVariables)
            sessions[id] = session
            session.main.$unseen
                .sink { [weak self] _ in self?.updateDockBadge() }
                .store(in: &bag)
        }
        if connect, !session.isConnected { session.connect() }
        selection = id
        return session
    }

    func close(_ id: UUID) {
        guard let s = sessions[id] else { return }
        s.disconnect()
        s.stopLog()
        sessions[id] = nil
        updateDockBadge()
    }

    var connectedCount: Int { sessions.values.filter(\.isConnected).count }

    func newWorld() {
        editingWorld = World(name: "New World", host: "", port: 4201)
        editingIsNew = true
    }

    func edit(_ id: UUID) {
        editingWorld = store.world(id)
        editingIsNew = false
    }

    func saveEdited(_ edited: World, password: String?) {
        let world = edited.normalized
        store.update(world)
        if let password { Keychain.setPassword(password, for: world.id) }
        sessions[world.id]?.worldChanged(world)
        if editingIsNew { selection = world.id }
        editingWorld = nil
    }

    func delete(_ id: UUID) {
        close(id)
        store.delete(id)
        if selection == id { selection = store.worlds.first?.id }
    }

    /// Moves to the next or previous open world (⌘⌥→ / ⌘⌥←).
    func cycle(_ step: Int) {
        let open = store.worlds.map(\.id).filter { sessions[$0] != nil }
        guard !open.isEmpty else { return }
        let i = selection.flatMap { open.firstIndex(of: $0) } ?? -1
        selection = open[(i + step + open.count) % open.count]
    }

    func select(index: Int) {
        let open = store.worlds.map(\.id).filter { sessions[$0] != nil }
        let list = open.isEmpty ? store.worlds.map(\.id) : open
        if index < list.count { selection = list[index] }
    }

    private func updateVisibility() {
        for (id, s) in sessions { s.isVisible = (id == selection) && NSApp.isActive }
        updateDockBadge()
    }

    func updateDockBadge() {
        let unseen = sessions.values.filter { !$0.isVisible }.map(\.main.unseenHighlights).reduce(0, +)
        NSApp.dockTile.badgeLabel = unseen > 0 ? "\(unseen)" : nil
    }
}
