import Foundation

struct VMConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = "Windows 11"
    var memoryMB = VMConfig.defaultMemoryMB
    var cpuCores = min(4, ProcessInfo.processInfo.activeProcessorCount)
    var diskGB = 64
    /// File names inside the VM folder
    var isoFile: String?
    var driversIsoFile: String?
    /// Attach the Windows ISO and boot from it (installation)
    var bootFromISO = true
    /// A saved state ("savevm") exists and should be restored on next start
    var hasSnapshot = false
    var touchMode: TouchMode = .direct
    var diskInterface: DiskInterface = .virtio

    /// NVMe cannot be saved with savevm in QEMU ("non-migratable device"), so VirtIO is the default.
    enum DiskInterface: String, Codable, CaseIterable {
        case virtio, nvme, ahci
        var title: String {
            switch self {
            case .virtio: "VirtIO (рекомендуется)"
            case .nvme: "NVMe"
            case .ahci: "SATA (AHCI)"
            }
        }
        var note: String {
            switch self {
            case .virtio: "Быстрый, поддерживает сохранение состояния. При установке Windows нужен драйвер viostor с ISO драйверов (кнопка «Загрузить драйвер»)."
            case .nvme: "Драйвер встроен в Windows, но сохранение состояния НЕ работает (ограничение QEMU)."
            case .ahci: "Поддерживает сохранение состояния. Медленнее VirtIO."
            }
        }
        var supportsSnapshot: Bool { self != .nvme }
    }

    enum TouchMode: String, Codable, CaseIterable {
        case direct, trackpad
        var title: String { self == .direct ? "Касание" : "Тачпад" }
    }

    static var deviceMemoryMB: Int { Int(ProcessInfo.processInfo.physicalMemory / 1_048_576) }
    static var defaultMemoryMB: Int {
        let half = deviceMemoryMB / 2
        return max(2048, min(4096, half / 512 * 512))
    }
}
