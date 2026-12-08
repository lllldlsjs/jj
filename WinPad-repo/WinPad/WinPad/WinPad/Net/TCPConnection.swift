import Foundation
import Network

/// Minimal async TCP client for the loopback VNC and QMP servers of QEMU.
/// Reads must be done from one task at a time; send() is thread-safe.
final class TCPConnection: @unchecked Sendable {
    private let conn: NWConnection
    private var buffer = Data()

    private init(_ conn: NWConnection) { self.conn = conn }

    /// Connects to 127.0.0.1:port, retrying while QEMU is still starting.
    static func connect(port: UInt16, attempts: Int = 120) async throws -> TCPConnection {
        for _ in 0..<attempts {
            try Task.checkCancellation()
            let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            if await waitReady(c) {
                return TCPConnection(c)
            }
            c.cancel()
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw WinPadError("Не удалось подключиться к QEMU (порт \(port)). Смотрите qemu.log.")
    }

    private static func waitReady(_ c: NWConnection) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let lock = NSLock()
            var finished = false
            let finish: (Bool) -> Void = { ok in
                lock.lock(); defer { lock.unlock() }
                if !finished { finished = true; cont.resume(returning: ok) }
            }
            c.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            c.start(queue: .global(qos: .userInitiated))
        }
    }

    func close() { conn.cancel() }

    func send(_ data: Data) {
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func fill(min n: Int) async throws {
        while buffer.count < n {
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                    if let error { cont.resume(throwing: error) }
                    else if let data, !data.isEmpty { cont.resume(returning: data) }
                    else if isComplete { cont.resume(throwing: WinPadError("Соединение закрыто")) }
                    else { cont.resume(returning: Data()) }
                }
            }
            buffer.append(chunk)
        }
    }

    func read(_ n: Int) async throws -> [UInt8] {
        if n == 0 { return [] }
        try await fill(min: n)
        let out = [UInt8](buffer.prefix(n))
        buffer = buffer.dropFirst(n)
        if buffer.isEmpty { buffer = Data() } else if buffer.startIndex > (1 << 22) { buffer = Data(buffer) }
        return out
    }

    func readLine() async throws -> String {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer = buffer[(nl + 1)...]
                if buffer.isEmpty { buffer = Data() }
                return String(decoding: line, as: UTF8.self)
            }
            try await fill(min: buffer.count + 1)
        }
    }
}

extension Array where Element == UInt8 {
    func u16(_ o: Int) -> Int { Int(self[o]) << 8 | Int(self[o + 1]) }
    func u32(_ o: Int) -> UInt32 { UInt32(self[o]) << 24 | UInt32(self[o + 1]) << 16 | UInt32(self[o + 2]) << 8 | UInt32(self[o + 3]) }
}

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.bigEndian) { append(contentsOf: $0) } }
}
