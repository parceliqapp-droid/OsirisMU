import Foundation
import Security
import OsirisCore

/// Where OsirisMU keeps its files: ~/Library/Application Support/OsirisMU.
enum AppPaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("OsirisMU", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var worldsFile: URL { support.appendingPathComponent("worlds.json") }

    static var defaultLogs: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("OsirisMU Logs", isDirectory: true)
    }
}

/// Saves character passwords in the macOS Keychain instead of the settings file.
enum Keychain {
    private static let service = "OsirisMU"

    static func password(for worldID: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: worldID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setPassword(_ password: String?, for worldID: UUID) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: worldID.uuidString,
        ]
        SecItemDelete(base as CFDictionary)
        guard let password, !password.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrLabel as String] = "OsirisMU world password"
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// The address book: every saved world, kept in worlds.json.
@MainActor
final class WorldStore: ObservableObject {
    @Published var worlds: [World] = [] {
        didSet { scheduleSave() }
    }
    private var saveWork: DispatchWorkItem?
    @Published var loadError: String?

    init() { load() }

    func load() {
        let url = AppPaths.worldsFile
        guard FileManager.default.fileExists(atPath: url.path) else {
            worlds = []
            return
        }
        do {
            let data = try Data(contentsOf: url)
            worlds = try JSONDecoder().decode([World].self, from: data)
        } catch {
            // Keep a copy rather than overwrite a file we couldn't read.
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            loadError = "Your saved worlds couldn't be read, so a copy was kept at \(backup.path)."
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = worlds
        let work = DispatchWorkItem {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(snapshot) {
                try? data.write(to: AppPaths.worldsFile, options: .atomic)
            }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func world(_ id: UUID) -> World? { worlds.first { $0.id == id } }

    func update(_ world: World) {
        if let i = worlds.firstIndex(where: { $0.id == world.id }) { worlds[i] = world } else { worlds.append(world) }
    }

    func delete(_ id: UUID) {
        worlds.removeAll { $0.id == id }
        Keychain.setPassword(nil, for: id)
    }

    func duplicate(_ id: UUID) -> World? {
        guard var copy = world(id) else { return nil }
        copy.id = UUID()
        copy.name += " copy"
        copy.highlights = copy.highlights.map { var h = $0; h.id = UUID(); return h }
        worlds.append(copy)
        return copy
    }
}
