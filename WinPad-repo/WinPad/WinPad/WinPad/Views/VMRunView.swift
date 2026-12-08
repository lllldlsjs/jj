import SwiftUI

@MainActor
struct VMRunView: View {
    @ObservedObject var session: VMSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showBar = true
    @State private var showKeys = false
    @State private var showImporter = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            DisplayRepresentable(session: session).ignoresSafeArea()
            overlay
            if !showBar {
                Button { showBar = true } label: {
                    Image(systemName: "chevron.down.circle.fill").font(.title2).opacity(0.6)
                }
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .safeAreaInset(edge: .top) { if showBar { topBar } }
        .safeAreaInset(edge: .bottom) { if showKeys { KeyBar(session: session) } }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty { session.importToShared(urls) }
        }
        .alert(session.alert ?? "", isPresented: Binding(get: { session.alert != nil }, set: { if !$0 { session.alert = nil } })) {}
        .onChange(of: scenePhase) { phase in
            // iOS freezes background apps anyway: pause cleanly and continue on return
            if phase == .background { session.pause() }
            if phase == .active { session.resume() }
        }
    }

    @ViewBuilder private var overlay: some View {
        switch session.state {
        case .starting:
            status(ProgressView().tint(.white), session.config.hasSnapshot ? "Восстановление состояния…" : "Запуск Windows…\nПри установке нажмите любую клавишу, когда появится «Press any key to boot from CD».")
        case .saving:
            status(ProgressView().tint(.white), session.busy ?? "Сохранение…")
        case .paused:
            status(Image(systemName: "pause.circle").font(.largeTitle), "Пауза")
        case .stopped:
            VStack(spacing: 16) {
                Text(session.config.hasSnapshot ? "Состояние сохранено" : "Машина выключена").font(.title2)
                Button("Закрыть") { dismiss() }.buttonStyle(.borderedProminent)
            }
            .padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .failed(let msg):
            VStack(spacing: 16) {
                Text("Ошибка").font(.title2)
                ScrollView { Text(msg).font(.footnote.monospaced()).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220)
                Button("Закрыть") { dismiss() }.buttonStyle(.borderedProminent)
            }
            .padding(24).frame(maxWidth: 520).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .running:
            if let busy = session.busy {
                Text(busy).padding(10).background(.ultraThinMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom).padding()
            }
        }
    }

    private func status<V: View>(_ icon: V, _ text: String) -> some View {
        VStack(spacing: 12) {
            icon
            Text(text).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white).padding(24)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 18) {
            Button { showBar = false } label: { Image(systemName: "chevron.up") }

            Button { session.softKeyboard.toggle() } label: {
                Image(systemName: session.softKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
            }
            Button { showKeys.toggle() } label: { Image(systemName: "command.square") }

            Picker("", selection: Binding(get: { session.config.touchMode }, set: { session.setTouchMode($0) })) {
                ForEach(VMConfig.TouchMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 170)

            Menu {
                Button { showImporter = true } label: { Label("Добавить файлы в Shared…", systemImage: "doc.badge.plus") }
                if session.sharedAttached {
                    Button { session.refreshSharedFolder() } label: { Label("Обновить диск WINPAD", systemImage: "arrow.clockwise") }
                    Button { session.detachShared() } label: { Label("Отключить диск WINPAD", systemImage: "eject") }
                } else {
                    Button { session.attachSharedFolder() } label: { Label("Подключить диск WINPAD", systemImage: "externaldrive.badge.plus") }
                }
            } label: { Image(systemName: "folder") }

            Spacer()

            Button { session.ctrlAltDel() } label: { Text("Ctrl+Alt+Del").font(.caption.bold()) }

            Menu {
                Button { session.saveStateAndQuit() } label: { Label("Сохранить состояние и выйти", systemImage: "square.and.arrow.down") }
                    .disabled(!session.config.diskInterface.supportsSnapshot)
                Button { session.powerButton() } label: { Label("Выключить Windows (кнопка питания)", systemImage: "power") }
                Button { session.reset() } label: { Label("Перезагрузить", systemImage: "arrow.counterclockwise") }
                Divider()
                Button(role: .destructive) { session.forceStop() } label: { Label("Принудительно выключить", systemImage: "xmark.octagon") }
            } label: { Image(systemName: "power").foregroundStyle(.red) }
        }
        .font(.title3)
        .padding(.horizontal).padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .disabled(session.state != .running && session.state != .paused)
    }
}

private struct DisplayRepresentable: UIViewRepresentable {
    let session: VMSession

    func makeUIView(context: Context) -> VNCDisplayView {
        let v = VNCDisplayView(frame: .zero)
        session.displayView = v
        return v
    }

    func updateUIView(_ uiView: VNCDisplayView, context: Context) {}
}

@MainActor
private struct KeyBar: View {
    @ObservedObject var session: VMSession

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(VMSession.Modifier.allCases, id: \.self) { m in
                    key(m.rawValue, active: session.activeModifiers.contains(m)) { session.toggle(m) }
                }
                key("Esc") { session.tap(KeySym.escape) }
                key("Tab") { session.tap(KeySym.tab) }
                key("Del") { session.tap(KeySym.delete) }
                key("←") { session.tap(KeySym.left) }
                key("↑") { session.tap(KeySym.up) }
                key("↓") { session.tap(KeySym.down) }
                key("→") { session.tap(KeySym.right) }
                key("Home") { session.tap(KeySym.home) }
                key("End") { session.tap(KeySym.end) }
                key("PgUp") { session.tap(KeySym.pageUp) }
                key("PgDn") { session.tap(KeySym.pageDown) }
                ForEach(1...12, id: \.self) { n in key("F\(n)") { session.tap(KeySym.f(n)) } }
                key("Alt+Tab") { session.combo([KeySym.alt, KeySym.tab]) }
                key("Win+R") { session.combo([KeySym.win, 0x72]) }
                key("Shift+F10") { session.combo([KeySym.shift, KeySym.f(10)]) }
                key("Win+Space (язык)") { session.combo([KeySym.win, 0x20]) }
            }
            .padding(8)
        }
        .background(.ultraThinMaterial)
    }

    private func key(_ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout.monospaced())
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(active ? Color.accentColor : Color.gray.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
