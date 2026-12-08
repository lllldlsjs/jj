import Foundation

/// QEMU Machine Protocol client: snapshots, power, hot-plugging the shared folder.
final class QMPClient: @unchecked Sendable {
    private var tcp: TCPConnection?
    private let lock = NSLock()
    private var nextId = 1
    private var pending: [Int: CheckedContinuation<Any?, Error>] = [:]
    private var readTask: Task<Void, Never>?

    func connect(port: UInt16) async throws {
        let tcp = try await TCPConnection.connect(port: port)
        _ = try await tcp.readLine()           // greeting {"QMP": ...}
        self.tcp = tcp
        readTask = Task.detached { [weak self] in await self?.readLoop(tcp) }
        _ = try await execute("qmp_capabilities")
    }

    func disconnect() {
        readTask?.cancel()
        tcp?.close()
        tcp = nil
        failAll(WinPadError("QMP отключён"))
    }

    private func failAll(_ error: Error) {
        lock.lock(); let p = pending; pending.removeAll(); lock.unlock()
        p.values.forEach { $0.resume(throwing: error) }
    }

    private func readLoop(_ tcp: TCPConnection) async {
        while !Task.isCancelled {
            guard let line = try? await tcp.readLine() else { break }
            guard let data = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = obj["id"] as? Int else { continue }   // events are ignored
            lock.lock(); let cont = pending.removeValue(forKey: id); lock.unlock()
            if let err = obj["error"] as? [String: Any] {
                cont?.resume(throwing: WinPadError(err["desc"] as? String ?? "Ошибка QMP"))
            } else {
                cont?.resume(returning: obj["return"])
            }
        }
        failAll(WinPadError("QEMU закрыл соединение"))
    }

    @discardableResult
    func execute(_ command: String, _ arguments: [String: Any]? = nil) async throws -> Any? {
        guard let tcp else { throw WinPadError("QMP не подключён") }
        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            let id = nextId; nextId += 1
            pending[id] = cont
            lock.unlock()
            var msg: [String: Any] = ["execute": command, "id": id]
            if let arguments { msg["arguments"] = arguments }
            var data = (try? JSONSerialization.data(withJSONObject: msg)) ?? Data()
            data.append(0x0A)
            tcp.send(data)
        }
    }

    /// Human monitor command (savevm/loadvm). Returns the text output: empty means success.
    func hmp(_ commandLine: String) async throws -> String {
        let r = try await execute("human-monitor-command", ["command-line": commandLine])
        return (r as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
