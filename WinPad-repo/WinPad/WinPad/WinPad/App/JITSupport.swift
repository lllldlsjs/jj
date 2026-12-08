import Foundation

/// JIT detection (same order of checks as UTM). Without JIT, QEMU's TCG compiler cannot run on iOS.
enum JITSupport {
    private(set) static var available = false
    private(set) static var method = "нет"

    /// JIT can also be enabled after launch (StikDebug attaches to an already running app).
    static func refresh() {
        #if WITH_JIT && !targetEnvironment(simulator)
        if !available && winpad_cs_debugged() != 0 {
            available = true; method = "отладчик (подключён после запуска)"
        }
        #endif
    }

    static func setup() {
        #if WITH_JIT && !targetEnvironment(simulator)
        if jb_spawn_ptrace_child(CommandLine.argc, CommandLine.unsafeArgv) {
            available = true; method = "ptrace (jailbreak)"
        } else if jb_has_jit_entitlement() {
            available = true; method = "entitlement (TrollStore)"
        } else if jb_has_cs_disabled() {
            available = true; method = "CS отключён"
        } else if jb_enable_ptrace_hack() && winpad_cs_debugged() != 0 {
            available = true; method = "отладчик (Xcode / StikDebug / SideStore)"
        }
        _ = jb_increase_memlimit()
        #else
        available = true; method = "симулятор"
        #endif
    }
}
