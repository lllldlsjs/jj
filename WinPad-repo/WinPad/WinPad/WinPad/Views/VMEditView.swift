import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct VMEditView: View {
    @EnvironmentObject private var store: VMStore
    @Environment(\.dismiss) private var dismiss
    @State var vm: VMConfig
    let isNew: Bool

    @State private var original: VMConfig?
    @State private var windowsISO: URL?
    @State private var driversISO: URL?
    @State private var pickTarget: PickTarget = .windows
    @State private var showPicker = false
    @State private var working = false
    @State private var error: String?

    enum PickTarget { case windows, drivers }

    init(vm: VMConfig, isNew: Bool) {
        _vm = State(initialValue: vm)
        _original = State(initialValue: vm)
        self.isNew = isNew
    }

    private var maxMemory: Int { max(2048, VMConfig.deviceMemoryMB - 1536) }
    private var isoType: UTType { UTType(filenameExtension: "iso") ?? .data }

    var body: some View {
        NavigationStack {
            Form {
                Section("Машина") {
                    TextField("Название", text: $vm.name)
                    Stepper("ОЗУ: \(vm.memoryMB) МБ", value: $vm.memoryMB, in: 1024...maxMemory, step: 512)
                    Stepper("Ядра: \(vm.cpuCores)", value: $vm.cpuCores, in: 1...ProcessInfo.processInfo.activeProcessorCount)
                    if isNew {
                        Stepper("Диск: \(vm.diskGB) ГБ", value: $vm.diskGB, in: 32...512, step: 16)
                        Text("Диск растёт по мере заполнения, место на телефоне занимается постепенно.")
                            .font(.caption).foregroundStyle(.secondary)
                        Picker("Контроллер диска", selection: $vm.diskInterface) {
                            ForEach(VMConfig.DiskInterface.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Text(vm.diskInterface.note).font(.caption).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Контроллер диска", value: vm.diskInterface.title)
                    }
                }
                Section {
                    Button { pickTarget = .windows; showPicker = true } label: {
                        Label(windowsISO?.lastPathComponent ?? vm.isoFile ?? "Выбрать ISO Windows 11 ARM64", systemImage: "opticaldisc")
                    }
                    Toggle("Загружаться с ISO (установка)", isOn: $vm.bootFromISO)
                    Button { pickTarget = .drivers; showPicker = true } label: {
                        Label(driversISO?.lastPathComponent ?? vm.driversIsoFile ?? "ISO с драйверами (virtio-win) — для интернета", systemImage: "shippingbox")
                    }
                    if vm.driversIsoFile != nil {
                        Button("Отключить ISO драйверов", role: .destructive) { vm.driversIsoFile = nil; driversISO = nil }
                    }
                } header: {
                    Text("Диски")
                } footer: {
                    Text("После установки Windows выключите «Загружаться с ISO». Сетевой драйвер NetKVM (ARM64) берётся с virtio-win.iso — см. README.")
                }
                if vm.hasSnapshot {
                    Section {
                        Button("Забыть сохранённое состояние (холодный старт)", role: .destructive) { vm.hasSnapshot = false }
                    }
                }
            }
            .navigationTitle(isNew ? "Новая ВМ" : vm.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(working) }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else { Button("Сохранить") { save() } }
                }
            }
            .fileImporter(isPresented: $showPicker,
                          allowedContentTypes: [isoType, .diskImage, .data]) { result in
                if case .success(let url) = result {
                    if pickTarget == .windows { windowsISO = url } else { driversISO = url }
                }
            }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {}
            .interactiveDismissDisabled(working)
        }
    }

    private func save() {
        working = true
        Task {
            do {
                if windowsISO != nil { vm.isoFile = "windows.iso" }
                if driversISO != nil { vm.driversIsoFile = "drivers.iso" }
                // The saved state only fits the same set of devices
                if let o = original, !isNew,
                   o.bootFromISO != vm.bootFromISO || (o.isoFile == nil) != (vm.isoFile == nil)
                    || (o.driversIsoFile == nil) != (vm.driversIsoFile == nil)
                    || o.memoryMB != vm.memoryMB || o.cpuCores != vm.cpuCores {
                    vm.hasSnapshot = false
                }
                if isNew { try store.create(vm) }
                if let url = windowsISO { try await store.importFile(url, into: vm, as: "windows.iso") }
                if let url = driversISO { try await store.importFile(url, into: vm, as: "drivers.iso") }
                if vm.driversIsoFile == nil {
                    try? FileManager.default.removeItem(at: store.folder(for: vm).appendingPathComponent("drivers.iso"))
                }
                store.save(vm)
                working = false
                dismiss()
            } catch {
                working = false
                self.error = error.localizedDescription
            }
        }
    }
}
