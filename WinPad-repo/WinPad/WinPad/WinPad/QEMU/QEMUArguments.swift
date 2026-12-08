import Foundation

/// Command line for Windows 11 ARM64 on QEMU "virt" (TCG/JIT emulation).
enum QEMUArguments {
    static let vncPort: UInt16 = 5900      // -vnc 127.0.0.1:0
    static let qmpPort: UInt16 = 4444
    static let snapshotName = "winpad"
    /// Hot-plugged shared folder (QMP ids)
    static let sharedNode = "winpadshared"
    static let sharedDevice = "winpadsharedusb"

    /// In -drive option strings a comma must be doubled.
    private static func esc(_ path: String) -> String { path.replacingOccurrences(of: ",", with: ",,") }

    static func build(config: VMConfig, folder: URL, loadSnapshot: Bool) -> [String] {
        let res = QEMURunner.resourcesURL
        let disk = folder.appendingPathComponent(VMStore.diskName).path
        var a: [String] = [
            "qemu-system-aarch64",
            "-L", res.path,
            "-nodefaults",
            "-machine", "virt,highmem=on,gic-version=3",
            "-cpu", "max,pauth-impdef=on",
            "-accel", "tcg,thread=multi,tb-size=256",
            "-smp", "cpus=\(config.cpuCores),sockets=1,cores=\(config.cpuCores),threads=1",
            "-m", "\(config.memoryMB)",
            // UEFI. Windows boots via \EFI\BOOT\BOOTAA64.EFI, so persistent UEFI variables are not required.
            "-bios", res.appendingPathComponent("edk2-aarch64-code.fd").path,
            // Screen: ramfb works with Windows' built-in "Microsoft Basic Display Adapter"
            "-device", "ramfb",
            // Keyboard + absolute mouse (touch) over USB — drivers are built into Windows
            // 8 ports: hot-plugging a device into the last free port makes QEMU add a usb-hub,
            // which would break restoring a saved state.
            "-device", "qemu-xhci,id=xhci,p2=8,p3=8",
            "-device", "usb-kbd,bus=xhci.0",
            "-device", "usb-tablet,bus=xhci.0",
            // System disk: qcow2 file in the app's Documents
            "-drive", "if=none,id=disk0,format=qcow2,file=\(esc(disk)),cache=writeback,discard=unmap,detect-zeroes=unmap",
            // Internet: user-mode NAT through the phone's connection (Wi-Fi / cellular)
            "-netdev", "user,id=net0",
            "-device", "virtio-net-pci,netdev=net0,id=nic0",
            "-rtc", "base=localtime",
            "-vnc", "127.0.0.1:0",
            "-qmp", "tcp:127.0.0.1:\(qmpPort),server=on,wait=off",
            "-monitor", "none",
            "-name", config.name,
        ]
        switch config.diskInterface {
        case .virtio:
            a += ["-device", "virtio-blk-pci,drive=disk0,bootindex=1"]
        case .nvme:
            a += ["-device", "nvme,drive=disk0,serial=WINPAD0001,bootindex=1"]
        case .ahci:
            a += ["-device", "ich9-ahci,id=ahci", "-device", "ide-hd,drive=disk0,bus=ahci.0,bootindex=1"]
        }
        if config.bootFromISO, let iso = config.isoFile {
            let p = folder.appendingPathComponent(iso).path
            a += ["-drive", "if=none,id=cd0,media=cdrom,readonly=on,file=\(esc(p))",
                  "-device", "usb-storage,drive=cd0,removable=on,bootindex=0"]
        }
        if let drv = config.driversIsoFile {
            let p = folder.appendingPathComponent(drv).path
            a += ["-drive", "if=none,id=cd1,media=cdrom,readonly=on,file=\(esc(p))",
                  "-device", "usb-storage,drive=cd1,removable=on"]
        }
        if loadSnapshot {
            a += ["-loadvm", snapshotName]
        }
        return a
    }
}
