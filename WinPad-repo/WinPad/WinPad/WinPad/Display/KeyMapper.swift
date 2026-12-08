import Foundation

/// X11 keysyms for VNC. QEMU converts them to PC scancodes (US layout),
/// so the Windows keyboard layout (EN/RU) decides the final character.
enum KeySym {
    static let backspace: UInt32 = 0xFF08, tab: UInt32 = 0xFF09, enter: UInt32 = 0xFF0D, escape: UInt32 = 0xFF1B
    static let delete: UInt32 = 0xFFFF, insert: UInt32 = 0xFF63, home: UInt32 = 0xFF50, end: UInt32 = 0xFF57
    static let pageUp: UInt32 = 0xFF55, pageDown: UInt32 = 0xFF56
    static let left: UInt32 = 0xFF51, up: UInt32 = 0xFF52, right: UInt32 = 0xFF53, down: UInt32 = 0xFF54
    static let shift: UInt32 = 0xFFE1, ctrl: UInt32 = 0xFFE3, alt: UInt32 = 0xFFE9, win: UInt32 = 0xFFEB
    static let capsLock: UInt32 = 0xFFE5, printScreen: UInt32 = 0xFF61
    static func f(_ n: Int) -> UInt32 { 0xFFBE + UInt32(n - 1) }
}

enum KeyMapper {
    /// Characters that need Shift on a US keyboard → unshifted key
    private static let shifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]
    /// Russian ЙЦУКЕН letters → the same physical key on QWERTY.
    /// Switch Windows to the Russian layout (Alt+Shift / Win+Space) and Cyrillic from the iOS keyboard types correctly.
    private static let cyrillic: [Character: Character] = [
        "й": "q", "ц": "w", "у": "e", "к": "r", "е": "t", "н": "y", "г": "u", "ш": "i", "щ": "o", "з": "p", "х": "[", "ъ": "]",
        "ф": "a", "ы": "s", "в": "d", "а": "f", "п": "g", "р": "h", "о": "j", "л": "k", "д": "l", "ж": ";", "э": "'",
        "я": "z", "ч": "x", "с": "c", "м": "v", "и": "b", "т": "n", "ь": "m", "б": ",", "ю": ".", "ё": "`",
    ]

    /// Text from the on-screen keyboard → (keysym, needsShift)
    static func strokes(for text: String) -> [(UInt32, Bool)] {
        var out: [(UInt32, Bool)] = []
        for ch in text {
            if ch == "\n" || ch == "\r" { out.append((KeySym.enter, false)); continue }
            if ch == "\t" { out.append((KeySym.tab, false)); continue }
            var c = ch, shift = false
            let lower = ch.lowercased().first ?? ch
            if let lat = cyrillic[lower] {
                shift = ch != lower && ch.isLetter
                c = lat
            } else if ch.isASCII, ch.isUppercase {
                shift = true; c = lower
            } else if let base = shifted[ch] {
                shift = true; c = base
            }
            // smart punctuation from iOS
            switch c {
            case "“", "”", "«", "»": c = "'"; shift = true
            case "‘", "’": c = "'"
            case "—", "–": c = "-"
            case "…": out += Array(repeating: (UInt32(46), false), count: 3); continue
            default: break
            }
            guard let scalar = c.unicodeScalars.first, scalar.isASCII else { continue }
            out.append((scalar.value, shift))
        }
        return out
    }

    /// Hardware keyboard: UIKeyboardHIDUsage raw value → keysym
    static func keysym(forHID usage: Int) -> UInt32? {
        switch usage {
        case 0x04...0x1D: return UInt32(0x61 + usage - 0x04)          // a…z
        case 0x1E...0x26: return UInt32(0x31 + usage - 0x1E)          // 1…9
        case 0x27: return 0x30                                       // 0
        case 0x3A...0x45: return KeySym.f(usage - 0x3A + 1)           // F1…F12
        default: break
        }
        let table: [Int: UInt32] = [
            0x28: KeySym.enter, 0x29: KeySym.escape, 0x2A: KeySym.backspace, 0x2B: KeySym.tab, 0x2C: 0x20,
            0x2D: 0x2D, 0x2E: 0x3D, 0x2F: 0x5B, 0x30: 0x5D, 0x31: 0x5C, 0x33: 0x3B, 0x34: 0x27, 0x35: 0x60,
            0x36: 0x2C, 0x37: 0x2E, 0x38: 0x2F, 0x39: KeySym.capsLock, 0x46: KeySym.printScreen,
            0x47: 0xFF14, 0x48: 0xFF13, 0x49: KeySym.insert, 0x4A: KeySym.home, 0x4B: KeySym.pageUp,
            0x4C: KeySym.delete, 0x4D: KeySym.end, 0x4E: KeySym.pageDown,
            0x4F: KeySym.right, 0x50: KeySym.left, 0x51: KeySym.down, 0x52: KeySym.up,
            0x64: 0x3C, // ISO key next to left shift
            0xE0: KeySym.ctrl, 0xE1: KeySym.shift, 0xE2: KeySym.alt, 0xE3: KeySym.win,
            0xE4: 0xFFE4, 0xE5: 0xFFE2, 0xE6: 0xFFEA, 0xE7: 0xFFEC,
        ]
        return table[usage]
    }
}
