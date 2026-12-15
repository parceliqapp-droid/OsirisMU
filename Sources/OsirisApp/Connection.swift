import Foundation
import Network

/// A TCP or TLS connection to a game, built on Network.framework.
/// Callbacks arrive on the main queue.
final class Connection {
    enum Status: Equatable {
        case idle, connecting, connected, failed(String), closed
    }

    var onStatus: ((Status) -> Void)?
    var onData: ((Data) -> Void)?

    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "OsirisMU.connection")
    private var timeoutWork: DispatchWorkItem?
    /// Give up if the server hasn't answered within this many seconds.
    var connectTimeout: TimeInterval = 20

    func open(host: String, port: Int, tls: Bool, allowUntrusted: Bool = false) {
        close()
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            onStatus?(.failed("The port \(port) isn't valid."))
            return
        }
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        tcp.noDelay = true
        tcp.connectionTimeout = Int(connectTimeout)
        let params: NWParameters
        if tls {
            let tlsOptions = NWProtocolTLS.Options()
            if allowUntrusted {
                sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { _, _, complete in
                    complete(true)
                }, queue)
            }
            params = NWParameters(tls: tlsOptions, tcp: tcp)
        } else {
            params = NWParameters(tls: nil, tcp: tcp)
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        connection = conn
        onStatus?(.connecting)
        let timeout = DispatchWorkItem { [weak self, weak conn] in
            guard let self, let conn, conn === self.connection else { return }
            self.connection = nil
            conn.cancel()
            self.onStatus?(.failed("The server didn't answer within \(Int(self.connectTimeout)) seconds. Check the host name and port. Some games use a different host than their website (for example, with or without \"www.\")."))
        }
        timeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + connectTimeout, execute: timeout)
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            DispatchQueue.main.async {
                guard let self, let conn, conn === self.connection else { return }
                switch state {
                case .ready:
                    self.timeoutWork?.cancel()
                    self.onStatus?(.connected)
                case .failed(let err):
                    self.onStatus?(.failed(Self.describe(err)))
                    self.connection = nil
                case .waiting(let err):
                    // No route yet (offline, DNS). Report it and stop rather than wait forever.
                    self.onStatus?(.failed(Self.describe(err)))
                    conn.cancel()
                    self.connection = nil
                case .cancelled:
                    self.onStatus?(.closed)
                default:
                    break
                }
            }
        }
        conn.start(queue: queue)
        receive(on: conn)
    }

    private func receive(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak conn] data, _, isComplete, error in
            DispatchQueue.main.async {
                guard let self, let conn, conn === self.connection else { return }
                if let data, !data.isEmpty { self.onData?(data) }
                if isComplete {
                    self.connection = nil
                    conn.cancel()
                    self.onStatus?(.closed)
                } else if let error {
                    self.connection = nil
                    conn.cancel()
                    self.onStatus?(.failed(Self.describe(error)))
                } else {
                    self.receive(on: conn)
                }
            }
        }
    }

    func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    func close() {
        timeoutWork?.cancel()
        if let c = connection {
            connection = nil
            c.cancel()
        }
    }

    var isOpen: Bool { connection != nil }

    static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED: return "The server refused the connection. It may be down, or the port may be wrong."
            case .ETIMEDOUT: return "The connection timed out."
            case .ENETUNREACH, .EHOSTUNREACH: return "The server can't be reached. Check your internet connection."
            case .ECONNRESET: return "The server closed the connection."
            default: return error.localizedDescription
            }
        case .dns: return "The server's name couldn't be found. Check the host name."
        case .tls: return "The secure (TLS) connection failed. The server may not support it on this port."
        default: return error.localizedDescription
        }
    }
}
