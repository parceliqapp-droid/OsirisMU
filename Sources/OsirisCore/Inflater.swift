import Foundation
import CZlib

/// Streaming zlib decompression for MCCP (MUD Client Compression Protocol).
final class Inflater {
    private var stream = z_stream()
    private var open = false
    /// True once the server ended the compressed stream.
    private(set) var finished = false

    init?() {
        let status = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        open = true
    }

    deinit {
        if open { inflateEnd(&stream) }
    }

    /// Decompresses `input`. Returns the output, and any bytes after the end of the
    /// compressed stream, which are plain telnet again.
    func inflate(_ input: [UInt8]) throws -> (output: [UInt8], leftover: [UInt8]) {
        guard !finished, !input.isEmpty else { return ([], input) }
        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 16384)
        var inputCopy = input
        var leftover: [UInt8] = []
        try inputCopy.withUnsafeMutableBufferPointer { inBuf in
            stream.next_in = inBuf.baseAddress
            stream.avail_in = uInt(inBuf.count)
            repeat {
                let status: Int32 = chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    return CZlib.inflate(&stream, Z_SYNC_FLUSH)
                }
                let produced = chunk.count - Int(stream.avail_out)
                output.append(contentsOf: chunk[0..<produced])
                if status == Z_STREAM_END {
                    finished = true
                    let remaining = Int(stream.avail_in)
                    if remaining > 0 { leftover = Array(input.suffix(remaining)) }
                    break
                }
                if status == Z_BUF_ERROR { break }
                if status != Z_OK { throw InflateError(code: status) }
            } while stream.avail_in > 0 || stream.avail_out == 0
        }
        stream.next_in = nil
        return (output, leftover)
    }

    struct InflateError: Error { let code: Int32 }
}

/// Compression used by tests and tools to simulate an MCCP server.
public enum Deflate {
    public static func compress(_ input: [UInt8]) -> [UInt8] {
        var stream = z_stream()
        deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        defer { deflateEnd(&stream) }
        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 16384)
        var inputCopy = input
        inputCopy.withUnsafeMutableBufferPointer { inBuf in
            stream.next_in = inBuf.baseAddress
            stream.avail_in = uInt(inBuf.count)
            var status: Int32 = Z_OK
            repeat {
                status = chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    return deflate(&stream, Z_FINISH)
                }
                output.append(contentsOf: chunk[0..<(chunk.count - Int(stream.avail_out))])
            } while status == Z_OK
        }
        return output
    }
}
