import Foundation

/// A value sent over MSDP (MUD Server Data Protocol).
public indirect enum MSDPValue: Hashable, Sendable, CustomStringConvertible {
    case string(String)
    case array([MSDPValue])
    case table([String: MSDPValue])

    public var description: String {
        switch self {
        case .string(let s): return s
        case .array(let a): return "[" + a.map(\.description).joined(separator: ", ") + "]"
        case .table(let t):
            return "{" + t.keys.sorted().map { "\($0): \(t[$0]!.description)" }.joined(separator: ", ") + "}"
        }
    }
}

enum MSDP {
    static let VAR: UInt8 = 1, VAL: UInt8 = 2, TABLE_OPEN: UInt8 = 3, TABLE_CLOSE: UInt8 = 4
    static let ARRAY_OPEN: UInt8 = 5, ARRAY_CLOSE: UInt8 = 6

    /// Parses an MSDP subnegotiation payload into variable → value pairs.
    static func parse(_ bytes: [UInt8]) -> [(String, MSDPValue)] {
        var i = 0
        var result: [(String, MSDPValue)] = []
        func readString() -> String {
            var s: [UInt8] = []
            while i < bytes.count, bytes[i] > ARRAY_CLOSE { s.append(bytes[i]); i += 1 }
            return String(decoding: s, as: UTF8.self)
        }
        func readValue() -> MSDPValue {
            guard i < bytes.count else { return .string("") }
            if bytes[i] == TABLE_OPEN {
                i += 1
                var table: [String: MSDPValue] = [:]
                while i < bytes.count, bytes[i] != TABLE_CLOSE {
                    if bytes[i] == VAR {
                        i += 1
                        let name = readString()
                        var values: [MSDPValue] = []
                        while i < bytes.count, bytes[i] == VAL { i += 1; values.append(readValue()) }
                        table[name] = values.count == 1 ? values[0] : .array(values)
                    } else { i += 1 }
                }
                i += 1
                return .table(table)
            }
            if bytes[i] == ARRAY_OPEN {
                i += 1
                var arr: [MSDPValue] = []
                while i < bytes.count, bytes[i] != ARRAY_CLOSE {
                    if bytes[i] == VAL { i += 1; arr.append(readValue()) } else { i += 1 }
                }
                i += 1
                return .array(arr)
            }
            return .string(readString())
        }
        while i < bytes.count {
            if bytes[i] == VAR {
                i += 1
                let name = readString()
                var values: [MSDPValue] = []
                while i < bytes.count, bytes[i] == VAL { i += 1; values.append(readValue()) }
                result.append((name, values.count == 1 ? values[0] : .array(values)))
            } else {
                i += 1
            }
        }
        return result
    }

    static func encode(_ name: String, _ value: String) -> [UInt8] {
        [VAR] + Array(name.utf8) + [VAL] + Array(value.utf8)
    }
}

enum GMCP {
    /// Splits "Package.Name {json}" into its package name and JSON text.
    static func parse(_ bytes: [UInt8]) -> (String, String) {
        let s = String(decoding: bytes, as: UTF8.self)
        if let space = s.firstIndex(where: { $0 == " " || $0 == "\n" }) {
            return (String(s[..<space]), String(s[s.index(after: space)...]).trimmingCharacters(in: .whitespaces))
        }
        return (s, "")
    }
}
