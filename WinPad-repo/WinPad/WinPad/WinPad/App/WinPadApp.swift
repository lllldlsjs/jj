import SwiftUI

@main
struct WinPadApp: App {
    @StateObject private var store = VMStore()

    init() {
        JITSupport.setup()
    }

    var body: some Scene {
        WindowGroup {
            VMListView()
                .environmentObject(store)
        }
    }
}
