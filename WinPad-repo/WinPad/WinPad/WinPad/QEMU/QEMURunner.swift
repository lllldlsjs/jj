import Foundation

/// Starts QEMU (qemu-aarch64-softmmu.framework) inside the app process.
final class QEMURunner {
    static let shared = QEMURunner()

    /// false after QEMU crashed via exit(): the app must be restarted before running a VM again.
    private(set) var canStart = true
    private var onExit: ((Int32, Bool) -> Void)?

    static var resourcesURL: URL { Bundle.main.bundleURL.appendingPathComponent("qemu", isDirectory: true) }
    static var logURL: URL { VMStore.documentsURL.appendingPathComponent("qemu.log") }

    var isRunning: Bool { winpad_qemu_running() != 0 }

    func start(arguments: [String], onExit: @escaping (Int32, Bool) -> Void) throws {
        guard canStart else {
            throw WinPadError("После аварийного завершения QEMU приложение нужно перезапустить (смахните его из списка приложений).")
        }
        guard let fwDir = Bundle.main.privateFrameworksPath else { throw WinPadError("Нет папки Frameworks") }
        let dylib = fwDir + "/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu"
        guard FileManager.default.fileExists(atPath: dylib) else {
            throw WinPadError("QEMU не встроен в приложение. Соберите проект с sysroot (см. README).")
        }

        try? FileManager.default.removeItem(at: Self.logURL)
        winpad_redirect_logs(Self.logURL.path)
        FileHandle.standardError.write(("WinPad: " + arguments.joined(separator: " ") + "\n").data(using: .utf8)!)

        self.onExit = onExit
        var cStrings = arguments.map { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        let errLen = 512
        var errBuf = [CChar](repeating: 0, count: errLen)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let rc: Int32 = cStrings.withUnsafeMutableBufferPointer { buf in
            buf.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buf.count) { argv in
                winpad_qemu_start(dylib, Int32(arguments.count), argv, { status, fatal, ctx in
                    guard let ctx else { return }
                    let runner = Unmanaged<QEMURunner>.fromOpaque(ctx).takeUnretainedValue()
                    runner.didExit(status: status, fatal: fatal != 0)
                }, ctx, &errBuf, errLen)
            }
        }
        if rc != 0 {
            throw WinPadError(String(cString: errBuf))
        }
    }

    private func didExit(status: Int32, fatal: Bool) {
        if fatal { canStart = false }
        let cb = onExit
        DispatchQueue.main.async { cb?(status, fatal) }
    }

    static func readLog() -> String {
        (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
    }
}

struct WinPadError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
