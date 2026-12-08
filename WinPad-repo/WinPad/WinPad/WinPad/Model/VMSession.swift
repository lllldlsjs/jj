import Foundation
import SwiftUI

/// One running VM: QEMU + VNC screen + QMP control.
@MainActor
final class VMSession: ObservableObject, Identifiable {
    enum State: Equatable {
        case starting, running, paused, saving, stopped
        case failed(String)
    }
    enum Modifier: String, CaseIterable {
        case ctrl = "Ctrl", alt = "Alt", shift = "Shift", win = "Win"
        var keysym: UInt32 {
            switch self { case .ctrl: KeySym.ctrl; case .alt: KeySym.alt; case .shift: KeySym.shift; case .win: KeySym.win }
        }
    }

    let id = UUID()
    @Published private(set) var state: State = .starting
    @Published var config: VMConfig
    @Published var sharedAttached = false
    @Published var busy: String?
    @Published var alert: String?
    @Published private(set) var activeModifiers: Set<Modifier> = []
    @Published var softKeyboard = false {
        didSet { displayView?.setSoftKeyboard(visible: softKeyboard) }
    }

    private let store: VMStore
    private let vnc = VNCClient()
    private let qmp = QMPClient()
    weak var displayView: VNCDisplayView? {
        didSet { bindDisplay() }
    }

    init(config: VMConfig, store: VMStore) {
        self.config = config
        self.store = store
    }

    // MARK: - Lifecycle

    func start() {
        let folder = store.folder(for: config)
        let restoring = config.hasSnapshot
        let args = QEMUArguments.build(config: config, folder: folder, loadSnapshot: restoring)
        do {
            try QEMURunner.shared.start(arguments: args) { [weak self] status, fatal in
                self?.qemuExited(status: status, fatal: fatal)
            }
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        Task {
            do {
                try await qmp.connect(port: QEMUArguments.qmpPort)
                try await vnc.connect(port: QEMUArguments.vncPort)
                if restoring {
                    // State is restored. If the app is killed now, the next start must boot the
                    // current disk, not roll back to the old snapshot.
                    config.hasSnapshot = false
                    store.save(config)
                }
                state = .running
            } catch {
                if case .starting = state { state = .failed(error.localizedDescription) }
            }
        }
    }

    private func qemuExited(status: Int32, fatal: Bool) {
        vnc.disconnect()
        qmp.disconnect()
        sharedAttached = false
        busy = nil
        if fatal || status != 0 {
            let log = QEMURunner.readLog().split(separator: "\n").suffix(6).joined(separator: "\n")
            state = .failed("QEMU остановился с ошибкой.\n\(log)")
        } else if case .failed = state {
        } else {
            state = .stopped
        }
    }

    private func bindDisplay() {
        guard let view = displayView else { return }
        vnc.onFrame = { [weak view] image in view?.show(image) }
        view.sendPointer = { [vnc] x, y, b in vnc.sendPointer(x: x, y: y, buttons: b) }
        view.sendKey = { [vnc] sym, down in vnc.sendKey(sym, down: down) }
        view.onKeyTyped = { [weak self] in self?.releaseModifiers() }
        view.trackpadMode = config.touchMode == .trackpad
    }

    func setTouchMode(_ mode: VMConfig.TouchMode) {
        config.touchMode = mode
        displayView?.trackpadMode = mode == .trackpad
        store.save(config)
    }

    // MARK: - Keys

    func toggle(_ m: Modifier) {
        if activeModifiers.contains(m) {
            vnc.sendKey(m.keysym, down: false); activeModifiers.remove(m)
        } else {
            vnc.sendKey(m.keysym, down: true); activeModifiers.insert(m)
        }
    }

    private func releaseModifiers() {
        for m in activeModifiers { vnc.sendKey(m.keysym, down: false) }
        activeModifiers.removeAll()
    }

    func tap(_ keysym: UInt32) {
        vnc.sendKey(keysym, down: true)
        vnc.sendKey(keysym, down: false)
        releaseModifiers()
    }

    func combo(_ keys: [UInt32]) {
        keys.forEach { vnc.sendKey($0, down: true) }
        keys.reversed().forEach { vnc.sendKey($0, down: false) }
    }

    func ctrlAltDel() { combo([KeySym.ctrl, KeySym.alt, KeySym.delete]) }

    // MARK: - Power

    func powerButton() { Task { try? await qmp.execute("system_powerdown") } }
    func reset() { Task { try? await qmp.execute("system_reset") } }
    func forceStop() { Task { try? await qmp.execute("quit") } }

    func pause() {
        guard state == .running else { return }
        Task { if (try? await qmp.execute("stop")) != nil { state = .paused } }
    }

    func resume() {
        guard state == .paused else { return }
        Task { if (try? await qmp.execute("cont")) != nil { state = .running } }
    }

    /// Saves the full VM state (RAM + devices) into disk.qcow2 and closes QEMU.
    /// Next start continues exactly where you left off.
    func saveStateAndQuit() {
        guard state == .running || state == .paused else { return }
        guard config.diskInterface.supportsSnapshot else {
            alert = "С диском NVMe QEMU не умеет сохранять состояние. Выключите Windows через «Пуск»."
            return
        }
        let previous = state
        state = .saving
        busy = "Сохранение состояния… Это может занять минуту."
        Task {
            do {
                if sharedAttached { try await detachSharedFolder() }
                try await qmp.execute("stop")
                let out = try await qmp.hmp("savevm \(QEMUArguments.snapshotName)")
                if !out.isEmpty { throw WinPadError(out) }
                config.hasSnapshot = true
                store.save(config)
                busy = "Состояние сохранено. Завершение…"
                _ = try? await qmp.execute("quit")
            } catch {
                _ = try? await qmp.execute("cont")
                state = previous == .paused ? .running : previous
                busy = nil
                alert = "Не удалось сохранить состояние: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Shared folder (Documents/Shared → USB drive "WINPAD" in Windows, read-only)

    func attachSharedFolder() {
        Task {
            do { try await attachShared() } catch { alert = "Папка обмена: \(error.localizedDescription)" }
        }
    }

    func detachShared() {
        Task {
            do { try await detachSharedFolder() } catch { alert = "Папка обмена: \(error.localizedDescription)" }
        }
    }

    /// Re-attach so Windows sees newly added files.
    func refreshSharedFolder() {
        Task {
            do {
                if sharedAttached { try await detachSharedFolder(); try await Task.sleep(nanoseconds: 1_500_000_000) }
                try await attachShared()
            } catch { alert = "Папка обмена: \(error.localizedDescription)" }
        }
    }

    private func attachShared() async throws {
        guard !sharedAttached else { return }
        try await qmp.execute("blockdev-add", [
            "driver": "vvfat", "node-name": QEMUArguments.sharedNode,
            "dir": VMStore.sharedURL.path, "fat-type": 32, "label": "WINPAD", "read-only": true,
        ])
        do {
            try await qmp.execute("device_add", [
                "driver": "usb-storage", "id": QEMUArguments.sharedDevice,
                "drive": QEMUArguments.sharedNode, "bus": "xhci.0", "removable": true,
            ])
        } catch {
            _ = try? await qmp.execute("blockdev-del", ["node-name": QEMUArguments.sharedNode])
            throw error
        }
        sharedAttached = true
    }

    private func detachSharedFolder() async throws {
        guard sharedAttached else { return }
        try await qmp.execute("device_del", ["id": QEMUArguments.sharedDevice])
        try await Task.sleep(nanoseconds: 700_000_000)
        _ = try? await qmp.execute("blockdev-del", ["node-name": QEMUArguments.sharedNode])
        sharedAttached = false
    }

    func importToShared(_ urls: [URL]) {
        busy = "Копирование файлов…"
        Task {
            do {
                try await store.importToShared(urls)
                busy = nil
                if state == .running { refreshSharedFolder() }
            } catch {
                busy = nil
                alert = "Копирование: \(error.localizedDescription)"
            }
        }
    }
}
