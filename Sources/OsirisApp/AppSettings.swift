import AppKit
import SwiftUI

/// App-wide preferences, stored in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var themeID: String { didSet { d.set(themeID, forKey: "themeID"); changed() } }
    @Published var fontName: String { didSet { d.set(fontName, forKey: "fontName"); changed() } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: "fontSize"); changed() } }
    @Published var boldIsBright: Bool { didSet { d.set(boldIsBright, forKey: "boldIsBright"); changed() } }
    @Published var showTimestamps: Bool { didSet { d.set(showTimestamps, forKey: "showTimestamps"); changed() } }
    @Published var notifyInBackground: Bool { didSet { d.set(notifyInBackground, forKey: "notifyInBackground") } }
    @Published var confirmDisconnectOnQuit: Bool { didSet { d.set(confirmDisconnectOnQuit, forKey: "confirmQuit") } }
    @Published var openAutoConnectWorlds: Bool { didSet { d.set(openAutoConnectWorlds, forKey: "openAutoConnect") } }

    /// Bumped whenever something that affects rendering changes.
    @Published private(set) var renderGeneration = 0

    private init() {
        d.register(defaults: [
            "themeID": "midnight", "fontName": "", "fontSize": 13.0, "boldIsBright": true,
            "showTimestamps": false, "notifyInBackground": true, "confirmQuit": true, "openAutoConnect": true,
        ])
        themeID = d.string(forKey: "themeID") ?? "midnight"
        fontName = d.string(forKey: "fontName") ?? ""
        fontSize = d.double(forKey: "fontSize")
        boldIsBright = d.bool(forKey: "boldIsBright")
        showTimestamps = d.bool(forKey: "showTimestamps")
        notifyInBackground = d.bool(forKey: "notifyInBackground")
        confirmDisconnectOnQuit = d.bool(forKey: "confirmQuit")
        openAutoConnectWorlds = d.bool(forKey: "openAutoConnect")
    }

    private func changed() { renderGeneration += 1 }

    var theme: Theme { Theme.named(themeID) }

    var font: NSFont {
        let size = CGFloat(max(8, min(40, fontSize)))
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: size) { return f }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var renderer: Renderer {
        Renderer(theme: theme, font: font, boldIsBright: boldIsBright, showTimestamps: showTimestamps)
    }

    static var monospacedFontNames: [String] {
        let fm = NSFontManager.shared
        return (fm.availableFontNames(with: .fixedPitchFontMask) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }
}
