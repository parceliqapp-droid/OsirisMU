import Foundation

/// An in-game editing request from a MOO (the `dns-org-mud-moo-simpleedit` package).
public struct MCPEditRequest: Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var reference: String
    public var name: String
    /// "moo-code", "string", or "string-list".
    public var type: String
    public var content: String
}

/// MOO Client Protocol 2.1: the out-of-band messages MOOs send as lines starting with `#$#`.
/// Atlantis supports it so MOO players can edit verbs and notes in a real editor.
struct MCPHandler {
    struct Message {
        var name: String
        var key: String?
        var args: [String: String]
        var multiline: [String: [String]] = [:]
        var dataTag: String?
    }

    enum Result {
        case notMCP
        /// The line was MCP and should be hidden. May carry lines to send and an edit request.
        case handled(send: [String], edit: MCPEditRequest?)
        /// An `#$"` quoted line: show this text instead.
        case quoted(String)
    }

    private(set) var authKey: String?
    private(set) var active = false
    private var pending: [String: Message] = [:]
    private(set) var serverPackages: [String: (String, String)] = [:]

    static let simpleEdit = "dns-org-mud-moo-simpleedit"

    mutating func reset() {
        authKey = nil
        active = false
        pending = [:]
        serverPackages = [:]
    }

    mutating func handle(line: String, enabled: Bool) -> Result {
        if line.hasPrefix("#$\"") { return .quoted(String(line.dropFirst(3))) }
        guard enabled, line.hasPrefix("#$#") else { return .notMCP }
        let body = String(line.dropFirst(3))

        // Multiline continuation: "#$#* TAG key: value"
        if body.hasPrefix("* ") {
            let rest = body.dropFirst(2)
            guard let sp = rest.firstIndex(of: " ") else { return .handled(send: [], edit: nil) }
            let tag = String(rest[..<sp])
            let kv = rest[rest.index(after: sp)...]
            if let colon = kv.range(of: ": "), pending[tag] != nil {
                let key = String(kv[..<colon.lowerBound]).lowercased()
                let value = String(kv[colon.upperBound...])
                pending[tag]!.multiline[key, default: []].append(value)
            }
            return .handled(send: [], edit: nil)
        }
        // Multiline end: "#$#: TAG"
        if body.hasPrefix(": ") {
            let tag = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if let msg = pending.removeValue(forKey: tag) { return finish(msg) }
            return .handled(send: [], edit: nil)
        }

        guard var msg = Self.parse(body) else { return .handled(send: [], edit: nil) }
        if msg.name == "mcp" {
            // Server announces MCP. Reply with our key and the packages we support.
            let key = String(UUID().uuidString.prefix(8)).lowercased()
            authKey = key
            active = true
            return .handled(send: [
                "#$#mcp authentication-key: \(key) version: 2.1 to: 2.1",
                "#$#mcp-negotiate-can \(key) package: mcp-negotiate min-version: 1.0 max-version: 2.0",
                "#$#mcp-negotiate-can \(key) package: \(Self.simpleEdit) min-version: 1.0 max-version: 1.0",
                "#$#mcp-negotiate-end \(key)",
            ], edit: nil)
        }
        // Everything else must carry our key, or it's spoofed text from another player.
        guard active, msg.key == authKey else { return .notMCP }
        if let tag = msg.dataTag {
            msg.multiline = [:]
            pending[tag] = msg
            return .handled(send: [], edit: nil)
        }
        return finish(msg)
    }

    private mutating func finish(_ msg: Message) -> Result {
        switch msg.name {
        case "mcp-negotiate-can":
            if let pkg = msg.args["package"] {
                serverPackages[pkg] = (msg.args["min-version"] ?? "1.0", msg.args["max-version"] ?? "1.0")
            }
        case "\(Self.simpleEdit)-content":
            let content = (msg.multiline["content"] ?? []).joined(separator: "\n")
            let req = MCPEditRequest(reference: msg.args["reference"] ?? "",
                                     name: msg.args["name"] ?? "Untitled",
                                     type: msg.args["type"] ?? "string-list",
                                     content: content)
            return .handled(send: [], edit: req)
        default:
            break
        }
        return .handled(send: [], edit: nil)
    }

    /// The lines to send back when the user saves an edit.
    func saveLines(for request: MCPEditRequest, content: String) -> [String] {
        guard let key = authKey else { return [] }
        let tag = String(Int.random(in: 100000...999999))
        var lines = ["#$#\(Self.simpleEdit)-set \(key) reference: \(Self.quote(request.reference)) type: \(request.type) content*: \"\" _data-tag: \(tag)"]
        for l in content.components(separatedBy: "\n") {
            lines.append("#$#* \(tag) content: \(l)")
        }
        lines.append("#$#: \(tag)")
        return lines
    }

    static func quote(_ s: String) -> String {
        if !s.isEmpty, s.allSatisfy({ !$0.isWhitespace && $0 != "\"" && $0 != "\\" && $0 != ":" }) { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Parses `name [key] k: v k2: "quoted v" ...`.
    static func parse(_ body: String) -> Message? {
        var tokens: [String] = []
        var cur = ""
        var inQuote = false
        var escape = false
        var hadQuote = false
        for ch in body {
            if escape { cur.append(ch); escape = false; continue }
            if inQuote {
                if ch == "\\" { escape = true } else if ch == "\"" { inQuote = false } else { cur.append(ch) }
                continue
            }
            if ch == "\"" { inQuote = true; hadQuote = true; continue }
            if ch == " " {
                if !cur.isEmpty || hadQuote { tokens.append(cur) }
                cur = ""
                hadQuote = false
                continue
            }
            cur.append(ch)
        }
        if !cur.isEmpty || hadQuote { tokens.append(cur) }
        guard let name = tokens.first?.lowercased(), !name.isEmpty else { return nil }
        var idx = 1
        var key: String?
        if idx < tokens.count, !tokens[idx].hasSuffix(":") {
            key = tokens[idx]
            idx += 1
        }
        var args: [String: String] = [:]
        var dataTag: String?
        while idx + 1 < tokens.count {
            var k = tokens[idx].lowercased()
            guard k.hasSuffix(":") else { idx += 1; continue }
            k.removeLast()
            let v = tokens[idx + 1]
            if k == "_data-tag" { dataTag = v } else {
                if k.hasSuffix("*") { k.removeLast() }
                args[k] = v
            }
            idx += 2
        }
        return Message(name: name, key: key, args: args, dataTag: dataTag)
    }
}
