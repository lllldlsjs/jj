import SwiftUI

@MainActor
struct VMListView: View {
    @EnvironmentObject private var store: VMStore
    @State private var editing: VMConfig?
    @State private var isNew = false
    @State private var session: VMSession?
    @State private var message: String?
    @State private var jitOK = JITSupport.available

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: jitOK ? "bolt.fill" : "bolt.slash")
                            .foregroundStyle(jitOK ? .green : .orange)
                        VStack(alignment: .leading) {
                            Text(jitOK ? "JIT включён" : "JIT не включён")
                            Text(jitOK ? JITSupport.method : "Запустите приложение через Xcode, StikDebug или установите через TrollStore.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Проверить") { JITSupport.refresh(); jitOK = JITSupport.available }
                    }
                }
                Section("Виртуальные машины") {
                    if store.vms.isEmpty {
                        Text("Нажмите «+», чтобы создать Windows 11 ARM").foregroundStyle(.secondary)
                    }
                    ForEach(store.vms) { vm in
                        row(vm)
                    }
                }
                Section {
                    Text("Диски ВМ и папка Shared находятся в «Файлы → На iPhone/iPad → WinPad». Файлы Windows хранятся в disk.qcow2 и не пропадают после выключения.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("WinPad")
            .toolbar {
                Button { isNew = true; editing = VMConfig() } label: { Image(systemName: "plus") }
            }
            .sheet(item: $editing) { vm in
                VMEditView(vm: vm, isNew: isNew)
                    .environmentObject(store)
            }
            .fullScreenCover(item: $session) { s in
                VMRunView(session: s)
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        }
    }

    private func row(_ vm: VMConfig) -> some View {
        HStack {
            Image(systemName: "pc").font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.name).font(.headline)
                Text("\(vm.memoryMB) МБ ОЗУ · \(vm.cpuCores) ядра · диск \(store.diskUsage(of: vm)) из \(vm.diskGB) ГБ")
                    .font(.caption).foregroundStyle(.secondary)
                if vm.hasSnapshot {
                    Label("Сохранённое состояние — продолжит с того же места", systemImage: "pause.circle")
                        .font(.caption).foregroundStyle(.blue)
                }
            }
            Spacer()
            Button { start(vm) } label: { Image(systemName: "play.fill").font(.title2) }
                .buttonStyle(.borderless)
        }
        .contextMenu {
            Button("Настройки") { isNew = false; editing = vm }
            Button("Удалить", role: .destructive) { store.delete(vm) }
        }
        .swipeActions {
            Button("Удалить", role: .destructive) { store.delete(vm) }
            Button("Настройки") { isNew = false; editing = vm }
        }
    }

    private func start(_ vm: VMConfig) {
        JITSupport.refresh()
        jitOK = JITSupport.available
        guard JITSupport.available else {
            message = "JIT не включён. Без него QEMU не может работать на iOS. Запустите WinPad из Xcode (Run), через StikDebug/SideStore «Enable JIT» или установите через TrollStore."
            return
        }
        guard !QEMURunner.shared.isRunning else { message = "Другая ВМ ещё работает."; return }
        let s = VMSession(config: vm, store: store)
        session = s
        s.start()
    }
}
