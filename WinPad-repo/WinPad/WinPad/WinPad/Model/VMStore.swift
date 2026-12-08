import Foundation

/// Stores VMs in Documents/VMs/<id>/ (config.json, disk.qcow2, ISO files).
/// Documents is visible in the Files app, so the disk and Shared folder survive and can be backed up.
@MainActor
final class VMStore: ObservableObject {
    @Published private(set) var vms: [VMConfig] = []

    static let diskName = "disk.qcow2"
    nonisolated static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    nonisolated static var vmsURL: URL { documentsURL.appendingPathComponent("VMs", isDirectory: true) }
    /// Files placed here appear in Windows as a USB drive "WINPAD"
    nonisolated static var sharedURL: URL { documentsURL.appendingPathComponent("Shared", isDirectory: true) }

    init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.vmsURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: Self.sharedURL, withIntermediateDirectories: true)
        load()
    }

    func folder(for vm: VMConfig) -> URL {
        Self.vmsURL.appendingPathComponent(vm.id.uuidString, isDirectory: true)
    }

    func load() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: Self.vmsURL, includingPropertiesForKeys: nil)) ?? []
        vms = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("config.json")) else { return nil }
            return try? JSONDecoder().decode(VMConfig.self, from: data)
        }.sorted { $0.name < $1.name }
    }

    func save(_ vm: VMConfig) {
        let url = folder(for: vm).appendingPathComponent("config.json")
        if let data = try? JSONEncoder().encode(vm) { try? data.write(to: url, options: .atomic) }
        if let i = vms.firstIndex(where: { $0.id == vm.id }) { vms[i] = vm } else { vms.append(vm) }
    }

    func create(_ vm: VMConfig) throws {
        let dir = folder(for: vm)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try QCOW2.create(at: dir.appendingPathComponent(Self.diskName), sizeBytes: UInt64(vm.diskGB) << 30)
        save(vm)
    }

    func delete(_ vm: VMConfig) {
        try? FileManager.default.removeItem(at: folder(for: vm))
        vms.removeAll { $0.id == vm.id }
    }

    /// Copies a file picked in the Files app into the VM folder (off the main thread, ISO can be 5+ GB).
    func importFile(_ src: URL, into vm: VMConfig, as name: String) async throws {
        let dst = folder(for: vm).appendingPathComponent(name)
        try await Self.copy(src, to: dst)
    }

    /// Copies files into the Shared folder.
    func importToShared(_ urls: [URL]) async throws {
        for src in urls {
            try await Self.copy(src, to: Self.sharedURL.appendingPathComponent(src.lastPathComponent))
        }
    }

    nonisolated private static func copy(_ src: URL, to dst: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: src, to: dst)
        }.value
    }

    func diskUsage(of vm: VMConfig) -> String {
        let url = folder(for: vm).appendingPathComponent(Self.diskName)
        let size = (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}
