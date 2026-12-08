import UIKit
import AVFoundation

/// Shows the VM screen and turns touches / mouse / keyboard into VNC input.
final class VNCDisplayView: UIView, UIKeyInput {
    var sendPointer: ((Int, Int, UInt8) -> Void)?
    var sendKey: ((UInt32, Bool) -> Void)?
    /// Called after a non-modifier key was typed (releases sticky Ctrl/Alt/Shift/Win)
    var onKeyTyped: (() -> Void)?
    var trackpadMode = false

    private var fbSize = CGSize(width: 1024, height: 768)
    private var cursor = CGPoint(x: 512, y: 384)
    private var buttons: UInt8 = 0
    private var scrollAccum: CGFloat = 0
    private var lastLongPress = CGPoint.zero
    private var softKeyboardVisible = false
    private let noKeyboard = UIView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        layer.contentsGravity = .resizeAspect
        layer.magnificationFilter = .linear
        setupGestures()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: CGImage) {
        fbSize = CGSize(width: image.width, height: image.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    // MARK: - Coordinates

    private var contentRect: CGRect { AVMakeRect(aspectRatio: fbSize, insideRect: bounds) }

    private func fbPoint(_ p: CGPoint) -> CGPoint {
        let r = contentRect
        guard r.width > 0, r.height > 0 else { return .zero }
        return clamp(CGPoint(x: (p.x - r.minX) / r.width * fbSize.width,
                             y: (p.y - r.minY) / r.height * fbSize.height))
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), fbSize.width - 1), y: min(max(p.y, 0), fbSize.height - 1))
    }

    private func pushPointer() { sendPointer?(Int(cursor.x), Int(cursor.y), buttons) }

    private func click(_ button: UInt8) {
        sendPointer?(Int(cursor.x), Int(cursor.y), buttons | button)
        sendPointer?(Int(cursor.x), Int(cursor.y), buttons)
    }

    // MARK: - Gestures
    // Касание: tap = left click at finger, drag = drag, long press / two fingers = right click, two-finger pan = scroll.
    // Тачпад: finger moves the cursor, tap = click at cursor, long press + move = drag, two fingers = right click.
    // Bluetooth mouse / trackpad: hover moves, buttons and wheel work directly.

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(onRightTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        let secondaryClick = UITapGestureRecognizer(target: self, action: #selector(onRightTap(_:)))
        secondaryClick.buttonMaskRequired = .secondary
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(onScroll(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(onScroll(_:)))
        wheel.allowedScrollTypesMask = .all
        wheel.maximumNumberOfTouches = 0
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(onHover(_:)))
        tap.require(toFail: twoFingerTap)
        [tap, twoFingerTap, secondaryClick, longPress, pan, twoFingerPan, wheel, hover].forEach(addGestureRecognizer)
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        if !trackpadMode { cursor = fbPoint(g.location(in: self)) }
        click(1)
        ensureFirstResponder()
    }

    @objc private func onRightTap(_ g: UITapGestureRecognizer) {
        if !trackpadMode || g.buttonMask == .secondary { cursor = fbPoint(g.location(in: self)) }
        click(4)
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        if trackpadMode {
            switch g.state {
            case .began:
                lastLongPress = p; buttons |= 1; pushPointer()
            case .changed:
                moveCursor(by: CGPoint(x: p.x - lastLongPress.x, y: p.y - lastLongPress.y))
                lastLongPress = p
            default:
                buttons &= ~1; pushPointer()
            }
        } else if g.state == .began {
            cursor = fbPoint(p); click(4)
        }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        if trackpadMode {
            let t = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            moveCursor(by: t)
            return
        }
        cursor = fbPoint(g.location(in: self))
        switch g.state {
        case .began: buttons |= 1
        case .ended, .cancelled, .failed: buttons &= ~1
        default: break
        }
        pushPointer()
    }

    private func moveCursor(by delta: CGPoint) {
        let scale = fbSize.width / max(contentRect.width, 1) * 1.6
        cursor = clamp(CGPoint(x: cursor.x + delta.x * scale, y: cursor.y + delta.y * scale))
        pushPointer()
    }

    @objc private func onScroll(_ g: UIPanGestureRecognizer) {
        if g.state == .began { scrollAccum = 0 }
        scrollAccum += g.translation(in: self).y
        g.setTranslation(.zero, in: self)
        let step: CGFloat = 24
        while abs(scrollAccum) >= step {
            click(scrollAccum > 0 ? 8 : 16)      // finger down = scroll up
            scrollAccum -= scrollAccum > 0 ? step : -step
        }
    }

    @objc private func onHover(_ g: UIHoverGestureRecognizer) {
        cursor = fbPoint(g.location(in: self))
        pushPointer()
    }

    // MARK: - Keyboard

    override var canBecomeFirstResponder: Bool { true }
    /// While the on-screen keyboard is "hidden" we stay first responder (hardware keyboard keeps working) with an empty input view.
    override var inputView: UIView? { softKeyboardVisible ? nil : noKeyboard }

    func ensureFirstResponder() { if !isFirstResponder { becomeFirstResponder() } }

    func setSoftKeyboard(visible: Bool) {
        softKeyboardVisible = visible
        if isFirstResponder { reloadInputViews() } else { becomeFirstResponder() }
    }

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .default

    var hasText: Bool { true }

    func insertText(_ text: String) {
        for (sym, shift) in KeyMapper.strokes(for: text) {
            if shift { sendKey?(KeySym.shift, true) }
            sendKey?(sym, true)
            sendKey?(sym, false)
            if shift { sendKey?(KeySym.shift, false) }
        }
        onKeyTyped?()
    }

    func deleteBackward() {
        sendKey?(KeySym.backspace, true)
        sendKey?(KeySym.backspace, false)
        onKeyTyped?()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = handle(presses, down: true)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = handle(presses, down: false)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = handle(presses, down: false)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    private func handle(_ presses: Set<UIPress>, down: Bool) -> Set<UIPress> {
        var rest = Set<UIPress>()
        for press in presses {
            if let key = press.key, let sym = KeyMapper.keysym(forHID: key.keyCode.rawValue) {
                sendKey?(sym, down)
            } else {
                rest.insert(press)
            }
        }
        return rest
    }
}
