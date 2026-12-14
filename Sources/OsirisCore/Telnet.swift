import Foundation

public enum Telnet {
    public static let IAC: UInt8 = 255
    public static let DONT: UInt8 = 254
    public static let DO: UInt8 = 253
    public static let WONT: UInt8 = 252
    public static let WILL: UInt8 = 251
    public static let SB: UInt8 = 250
    public static let GA: UInt8 = 249
    public static let NOP: UInt8 = 241
    public static let SE: UInt8 = 240
    public static let EOR: UInt8 = 239

    public enum Option: UInt8 {
        case binary = 0
        case echo = 1
        case sga = 3
        case ttype = 24
        case eor = 25
        case naws = 31
        case charset = 42
        case msdp = 69
        case mssp = 70
        case compress = 85
        case compress2 = 86
        case gmcp = 201
    }
}

/// Low-level output of the telnet byte parser.
enum TelnetToken: Equatable {
    case data(UInt8)
    case command(UInt8)              // GA, EOR, NOP ...
    case negotiate(UInt8, UInt8)     // verb (WILL/WONT/DO/DONT), option
    case subnegotiation(UInt8, [UInt8])
}

/// A byte-at-a-time telnet state machine. It keeps state across network chunks.
struct TelnetParser {
    private enum State { case data, iac, verb(UInt8), sb, sbData(UInt8), sbIAC(UInt8) }
    private var state: State = .data
    private var sbBuffer: [UInt8] = []

    mutating func feed(_ byte: UInt8) -> TelnetToken? {
        switch state {
        case .data:
            if byte == Telnet.IAC { state = .iac; return nil }
            return .data(byte)
        case .iac:
            switch byte {
            case Telnet.IAC:
                state = .data
                return .data(Telnet.IAC)
            case Telnet.WILL, Telnet.WONT, Telnet.DO, Telnet.DONT:
                state = .verb(byte)
                return nil
            case Telnet.SB:
                state = .sb
                return nil
            default:
                state = .data
                return .command(byte)
            }
        case .verb(let verb):
            state = .data
            return .negotiate(verb, byte)
        case .sb:
            sbBuffer = []
            state = .sbData(byte)
            return nil
        case .sbData(let opt):
            if byte == Telnet.IAC { state = .sbIAC(opt) } else { sbBuffer.append(byte) }
            return nil
        case .sbIAC(let opt):
            if byte == Telnet.SE {
                state = .data
                let payload = sbBuffer
                sbBuffer = []
                return .subnegotiation(opt, payload)
            }
            if byte == Telnet.IAC { sbBuffer.append(Telnet.IAC) }
            state = .sbData(opt)
            return nil
        }
    }
}

extension Telnet {
    static func negotiation(_ verb: UInt8, _ option: UInt8) -> Data {
        Data([IAC, verb, option])
    }

    static func subnegotiation(_ option: UInt8, _ payload: [UInt8]) -> Data {
        var out: [UInt8] = [IAC, SB, option]
        for b in payload {
            out.append(b)
            if b == IAC { out.append(IAC) }
        }
        out += [IAC, SE]
        return Data(out)
    }

    /// Doubles IAC bytes so user text can't be mistaken for telnet commands.
    static func escape(_ data: Data) -> Data {
        guard data.contains(IAC) else { return data }
        var out = Data(capacity: data.count + 4)
        for b in data {
            out.append(b)
            if b == IAC { out.append(IAC) }
        }
        return out
    }
}
