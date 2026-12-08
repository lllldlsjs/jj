import Foundation
import CoreGraphics

/// Small RFB 3.8 client for QEMU's built-in VNC server on 127.0.0.1 (no auth, Raw/CopyRect/DesktopSize).
final class VNCClient: @unchecked Sendable {
    private var tcp: TCPConnection?
    private var task: Task<Void, Never>?
    private(set) var width = 0
    private(set) var height = 0
    private var fb: [UInt8] = []

    /// Called on the main thread with every new screen image.
    var onFrame: ((CGImage) -> Void)?
    var onDisconnect: (() -> Void)?

    func connect(port: UInt16) async throws {
        let tcp = try await TCPConnection.connect(port: port)
        try await handshake(tcp)
        self.tcp = tcp
        task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do { try await self.loop(tcp) } catch {}
            DispatchQueue.main.async { self.onDisconnect?() }
        }
    }

    func disconnect() {
        task?.cancel()
        tcp?.close()
        tcp = nil
    }

    // MARK: - Protocol

    private func handshake(_ tcp: TCPConnection) async throws {
        _ = try await tcp.read(12)                                  // "RFB 003.008\n"
        tcp.send(Data("RFB 003.008\n".utf8))
        let n = Int(try await tcp.read(1)[0])
        if n == 0 {
            let len = Int(try await tcp.read(4).u32(0))
            let reason = try await tcp.read(len)
            throw WinPadError("VNC: " + String(decoding: reason, as: UTF8.self))
        }
        let types = try await tcp.read(n)
        guard types.contains(1) else { throw WinPadError("VNC требует пароль") }
        tcp.send(Data([1]))                                         // security: None
        guard try await tcp.read(4).u32(0) == 0 else { throw WinPadError("VNC: отказ в доступе") }
        tcp.send(Data([1]))                                         // ClientInit, shared
        let initMsg = try await tcp.read(24)
        let nameLen = Int(initMsg.u32(20))
        _ = try await tcp.read(nameLen)
        resize(initMsg.u16(0), initMsg.u16(2))

        // SetPixelFormat: 32bpp little-endian XRGB (= BGRX bytes)
        var pf = Data([0, 0, 0, 0])
        pf.append(contentsOf: [32, 24, 0, 1])                       // bpp, depth, big-endian, true-colour
        pf.appendBE(UInt16(255)); pf.appendBE(UInt16(255)); pf.appendBE(UInt16(255))
        pf.append(contentsOf: [16, 8, 0, 0, 0, 0])                  // shifts + padding
        tcp.send(pf)

        // SetEncodings: Raw, CopyRect, DesktopSize
        let encodings: [Int32] = [1, 0, -223]
        var se = Data([2, 0])
        se.appendBE(UInt16(encodings.count))
        encodings.forEach { se.appendBE($0) }
        tcp.send(se)
        requestUpdate(tcp, incremental: false)
    }

    private func resize(_ w: Int, _ h: Int) {
        width = w; height = h
        fb = [UInt8](repeating: 0, count: max(1, w * h * 4))
    }

    private func requestUpdate(_ tcp: TCPConnection, incremental: Bool) {
        var d = Data([3, incremental ? 1 : 0])
        d.appendBE(UInt16(0)); d.appendBE(UInt16(0))
        d.appendBE(UInt16(width)); d.appendBE(UInt16(height))
        tcp.send(d)
    }

    private func loop(_ tcp: TCPConnection) async throws {
        while !Task.isCancelled {
            let type = try await tcp.read(1)[0]
            switch type {
            case 0: // FramebufferUpdate
                let hdr = try await tcp.read(3)
                let count = hdr.u16(1)
                var resized = false
                for _ in 0..<count {
                    let r = try await tcp.read(12)
                    let x = r.u16(0), y = r.u16(2), w = r.u16(4), h = r.u16(6)
                    let enc = Int32(bitPattern: r.u32(8))
                    switch enc {
                    case 0:
                        let pixels = try await tcp.read(w * h * 4)
                        blit(pixels, x: x, y: y, w: w, h: h)
                    case 1:
                        let src = try await tcp.read(4)
                        copyRect(sx: src.u16(0), sy: src.u16(2), x: x, y: y, w: w, h: h)
                    case -223:
                        resize(w, h); resized = true
                    default:
                        throw WinPadError("VNC: неизвестная кодировка \(enc)")
                    }
                }
                publish()
                requestUpdate(tcp, incremental: !resized)
            case 1: // SetColourMapEntries
                let h = try await tcp.read(5)
                _ = try await tcp.read(h.u16(3) * 6)
            case 2: // Bell
                break
            case 3: // ServerCutText
                let h = try await tcp.read(7)
                _ = try await tcp.read(Int(h.u32(3)))
            default:
                throw WinPadError("VNC: неизвестное сообщение \(type)")
            }
        }
    }

    private func blit(_ px: [UInt8], x: Int, y: Int, w: Int, h: Int) {
        guard x + w <= width, y + h <= height else { return }
        let rowBytes = w * 4
        px.withUnsafeBytes { src in
            fb.withUnsafeMutableBytes { dst in
                for row in 0..<h {
                    let d = ((y + row) * width + x) * 4
                    dst.baseAddress!.advanced(by: d).copyMemory(from: src.baseAddress!.advanced(by: row * rowBytes), byteCount: rowBytes)
                }
            }
        }
    }

    private func copyRect(sx: Int, sy: Int, x: Int, y: Int, w: Int, h: Int) {
        guard sx + w <= width, sy + h <= height, x + w <= width, y + h <= height else { return }
        var tmp = [UInt8](repeating: 0, count: w * h * 4)
        fb.withUnsafeBytes { src in
            tmp.withUnsafeMutableBytes { dst in
                for row in 0..<h {
                    dst.baseAddress!.advanced(by: row * w * 4)
                        .copyMemory(from: src.baseAddress!.advanced(by: ((sy + row) * width + sx) * 4), byteCount: w * 4)
                }
            }
        }
        blit(tmp, x: x, y: y, w: w, h: h)
    }

    private func publish() {
        guard width > 0, height > 0,
              let provider = CGDataProvider(data: Data(fb) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return }
        DispatchQueue.main.async { [weak self] in self?.onFrame?(image) }
    }

    // MARK: - Input

    /// buttons: 1 left, 2 middle, 4 right, 8 wheel up, 16 wheel down
    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        var d = Data([5, buttons])
        d.appendBE(UInt16(clamping: max(0, x))); d.appendBE(UInt16(clamping: max(0, y)))
        tcp?.send(d)
    }

    func sendKey(_ keysym: UInt32, down: Bool) {
        var d = Data([4, down ? 1 : 0, 0, 0])
        d.appendBE(keysym)
        tcp?.send(d)
    }
}
