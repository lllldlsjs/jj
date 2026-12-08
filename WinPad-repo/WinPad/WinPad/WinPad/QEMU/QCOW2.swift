import Foundation

/// Creates an empty qcow2 (v3) image without qemu-img.
/// Layout (same as qemu-img with 64 KiB clusters): 0 header, 1 refcount table, 2 refcount block, 3 L1 table.
enum QCOW2 {
    static func create(at url: URL, sizeBytes: UInt64) throws {
        let clusterBits: UInt32 = 16
        let cluster = UInt64(1) << clusterBits
        let l2Entries = cluster / 8
        let bytesPerL1 = cluster * l2Entries               // 512 MiB per L1 entry
        let l1Size = UInt32((sizeBytes + bytesPerL1 - 1) / bytesPerL1)
        guard UInt64(l1Size) * 8 <= cluster else { throw WinPadError("Слишком большой диск") }

        var file = Data(count: Int(cluster * 4))
        func put32(_ v: UInt32, _ off: Int) { withUnsafeBytes(of: v.bigEndian) { file.replaceSubrange(off..<off+4, with: $0) } }
        func put64(_ v: UInt64, _ off: Int) { withUnsafeBytes(of: v.bigEndian) { file.replaceSubrange(off..<off+8, with: $0) } }
        func put16(_ v: UInt16, _ off: Int) { withUnsafeBytes(of: v.bigEndian) { file.replaceSubrange(off..<off+2, with: $0) } }

        put32(0x514649FB, 0)          // magic "QFI\xfb"
        put32(3, 4)                   // version
        put64(0, 8)                   // backing_file_offset
        put32(0, 16)                  // backing_file_size
        put32(clusterBits, 20)
        put64(sizeBytes, 24)          // virtual size
        put32(0, 32)                  // crypt_method
        put32(l1Size, 36)
        put64(cluster * 3, 40)        // l1_table_offset
        put64(cluster * 1, 48)        // refcount_table_offset
        put32(1, 56)                  // refcount_table_clusters
        put32(0, 60)                  // nb_snapshots
        put64(0, 64)                  // snapshots_offset
        put64(0, 72)                  // incompatible_features
        put64(0, 80)                  // compatible_features
        put64(0, 88)                  // autoclear_features
        put32(4, 96)                  // refcount_order (16-bit refcounts)
        put32(104, 100)               // header_length
        // header extensions end marker at 104 is already zero

        put64(cluster * 2, Int(cluster))            // refcount table[0] -> refcount block
        for i in 0..<4 { put16(1, Int(cluster * 2) + i * 2) }  // clusters 0..3 used once

        try file.write(to: url, options: .atomic)
    }
}
