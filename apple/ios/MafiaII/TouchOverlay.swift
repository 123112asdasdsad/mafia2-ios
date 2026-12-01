// Touch controls over the game, ported from the Android build (android/java/com/mafia2re/game/TouchControls.java):
// the same buttons, keys and situations (on foot, in a car, menus, the "more" and weapon rows), a movement stick on
// the left that presses W/A/S/D (sprint at the rim), the camera on the right half as relative mouse motion, and in
// the menus the finger as the mouse cursor. Input goes to the host through apple_bridge.cpp as SDL events.
// The controls hide while a game controller is connected and fade out during movies.
import CoreHaptics
import GameController
import UIKit

final class TouchOverlay: UIView {
    static weak var shared: TouchOverlay?

    // SDL scancodes (SDL_scancode.h)
    enum SC {
        static let a = 4, c = 6, d = 7, e = 8, f = 9, l = 15, m = 16, q = 20, r = 21, s = 22, w = 26, one = 30
        static let enter = 40, escape = 41, space = 44, period = 55
        static let right = 79, left = 80, down = 81, up = 82
        static let kp2 = 90, kp4 = 92, kp6 = 94, kp8 = 96
        static let lctrl = 224, lshift = 225
    }
    enum Mouse { static let left = 1, middle = 2, right = 3 }
    struct Ctx: OptionSet {
        let rawValue: Int
        static let foot = Ctx(rawValue: 1), car = Ctx(rawValue: 2), menu = Ctx(rawValue: 4)
        static let more = Ctx(rawValue: 8), weap = Ctx(rawValue: 16)
    }

    final class Button {
        let label: String, key: Int, mouse: Int
        let fromRight: Bool, dx: CGFloat, fromBottom: Bool, dy: CGFloat, radius: CGFloat
        let ctx: Ctx
        var center = CGPoint.zero
        var r: CGFloat = 0
        var touch: UITouch?
        init(_ label: String, key: Int = 0, mouse: Int = 0, right: Bool, _ dx: CGFloat, bottom: Bool, _ dy: CGFloat,
             _ radius: CGFloat, _ ctx: Ctx) {
            self.label = label; self.key = key; self.mouse = mouse
            self.fromRight = right; self.dx = dx; self.fromBottom = bottom; self.dy = dy; self.radius = radius
            self.ctx = ctx
        }
        var isRowToggle: Bool { key == 0 && mouse == 0 }
        func hit(_ p: CGPoint) -> Bool {
            let x = p.x - center.x, y = p.y - center.y
            return x * x + y * y <= r * r * 1.25
        }
    }

    // Positions in points from a corner, as the Android layout's dp offsets (TouchControls.buttons).
    private let buttons: [Button] = [
        Button("ПАУЗА", key: SC.escape, right: true, 92, bottom: false, 34, 17, [.foot, .car, .menu]),
        Button("ОК", key: SC.enter, right: true, 136, bottom: false, 34, 17, .menu),
        Button("КАРТА", key: SC.m, right: true, 136, bottom: false, 34, 17, [.foot, .car]),
        Button("ОРУЖИЕ", right: true, 180, bottom: false, 34, 17, [.foot, .car]),
        Button("ЕЩЁ", right: true, 224, bottom: false, 34, 17, .foot),
        Button("ГРАНАТА", key: SC.one, right: true, 224, bottom: false, 78, 17, .more),
        Button("КАМЕРА", mouse: Mouse.middle, right: true, 92, bottom: false, 78, 17, .more),
        Button("ПРИСЕД", key: SC.c, right: true, 180, bottom: false, 78, 17, .more),
        Button("БЕГ", key: SC.lshift, right: true, 136, bottom: false, 78, 17, .more),
        Button("ОГОНЬ", mouse: Mouse.left, right: true, 66, bottom: true, 66, 34, [.foot, .car]),
        Button("ПРИЦЕЛ", mouse: Mouse.right, right: true, 164, bottom: true, 60, 24, [.foot, .car]),
        Button("ДЕЙСТВИЕ", key: SC.e, right: true, 136, bottom: true, 136, 22, .foot),
        Button("ПРЫЖОК", key: SC.space, right: true, 62, bottom: true, 162, 22, .foot),
        Button("СЕСТЬ", key: SC.f, right: true, 240, bottom: true, 104, 19, .foot),
        Button("УКРЫТИЕ", key: SC.lctrl, right: true, 182, bottom: true, 200, 19, .foot),
        Button("ОБОЙМА", key: SC.r, right: true, 96, bottom: true, 236, 17, .foot),
        Button("УДАР", key: SC.q, right: true, 238, bottom: true, 32, 19, .foot),
        Button("РУЧНИК", key: SC.space, right: true, 136, bottom: true, 136, 24, .car),
        Button("ВЫЙТИ", key: SC.f, right: true, 62, bottom: true, 162, 20, .car),
        Button("СИГНАЛ", key: SC.e, right: true, 240, bottom: true, 104, 17, .car),
        Button("ЛИМИТ", key: SC.l, right: true, 312, bottom: false, 34, 17, .car),
        Button("ГАЗ", key: SC.w, right: true, 182, bottom: true, 200, 24, .car),
        Button("ТОРМОЗ", key: SC.s, right: true, 96, bottom: true, 236, 20, .car),
        Button("КАМЕРА", mouse: Mouse.middle, right: true, 224, bottom: false, 34, 17, .car),
        Button("РАДИО", key: SC.period, right: true, 268, bottom: false, 34, 17, .car),
        Button("НАЗАД", key: SC.lshift, right: true, 240, bottom: true, 32, 17, .car),
        Button("ВИНТОВКИ", key: SC.kp2, right: true, 224, bottom: false, 122, 19, .weap),
        Button("КУЛАКИ", key: SC.kp4, right: true, 180, bottom: false, 122, 19, .weap),
        Button("ПИСТОЛЕТЫ", key: SC.kp6, right: true, 136, bottom: false, 122, 19, .weap),
        Button("АВТОМАТЫ", key: SC.kp8, right: true, 92, bottom: false, 122, 19, .weap),
        Button("ВВЕРХ", key: SC.up, right: false, 120, bottom: true, 190, 26, .menu),
        Button("ВНИЗ", key: SC.down, right: false, 120, bottom: true, 70, 26, .menu),
        Button("ВЛЕВО", key: SC.left, right: false, 60, bottom: true, 130, 26, .menu),
        Button("ВПРАВО", key: SC.right, right: false, 180, bottom: true, 130, 26, .menu),
    ]

    // settings (UserDefaults; the Android build's gear menu has the same ones)
    private let defaults = UserDefaults.standard
    private var camGain: CGFloat { CGFloat(defaults.object(forKey: "camGain") as? Double ?? 1.0) }
    private var invertY: Bool { defaults.bool(forKey: "invertY") }
    private var autoRun: Bool { defaults.object(forKey: "autoRun") as? Bool ?? true }

    // situation (m2_game_state)
    private var gameMode = false, inCar = false, manualCar = false, stateKnown = false, lastPlayer = false
    private var movie = false, moreOpen = false, weaponOpen = false
    private var showDuringMovieUntil = Date.distantPast
    private var padConnected = false

    // stick
    private let stickR: CGFloat = 60
    private var stickHome = CGPoint.zero, stickCenter = CGPoint.zero, knob = CGPoint.zero
    private var stickTouch: UITouch?
    private var dirDown = [false, false, false, false]  // W A S D
    private var stickRun = false, runButtonHeld = false, shiftDown = false
    // camera / menu cursor
    private var lookTouch: UITouch?
    private var lookLast = CGPoint.zero
    private var mouseDown = false

    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let fpsLabel = UILabel()
    private var link: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
        fpsLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        fpsLabel.textColor = UIColor(white: 1, alpha: 0.9)
        fpsLabel.numberOfLines = 0
        fpsLabel.backgroundColor = UIColor(white: 0, alpha: 0.45)
        fpsLabel.isHidden = true  // shown once the host has statistics (setting stats)
        addSubview(fpsLabel)
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 15)
        link?.add(to: .main, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(padsChanged),
                                               name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(padsChanged),
                                               name: .GCControllerDidDisconnect, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // A listed controller is not proof of one in the hand: iOS lists a "Gamepad MFi" with none connected (seen in the
    // simulator; on the phone the touch controls never showed). The touch controls hide once a controller is actually
    // used and come back at the next touch of the screen.
    @objc private func padsChanged() {
        if padConnected && GCController.controllers().isEmpty {
            padConnected = false
            setNeedsDisplay()
        }
    }

    private func padInUse() -> Bool {
        for c in GCController.controllers() {
            guard let g = c.extendedGamepad else { continue }
            if g.allButtons.contains(where: { $0.isPressed }) { return true }
            for stick in [g.leftThumbstick, g.rightThumbstick]
                where abs(stick.xAxis.value) > 0.4 || abs(stick.yAxis.value) > 0.4 { return true }
        }
        return false
    }

    // ---- layout ----
    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = safeAreaInsets
        let w = bounds.width, h = bounds.height
        for b in buttons {
            b.r = b.radius
            let x = b.fromRight ? w - inset.right - b.dx : inset.left + b.dx
            let y = b.fromBottom ? h - inset.bottom - b.dy : inset.top + b.dy
            b.center = CGPoint(x: x, y: y)
        }
        stickHome = CGPoint(x: inset.left + 130, y: h - inset.bottom - 120)
        if stickTouch == nil { stickCenter = stickHome; knob = stickHome }
        fpsLabel.frame = CGRect(x: inset.left + 8, y: inset.top + 4, width: 120, height: 14)
        setNeedsDisplay()
    }

    // ---- situation ----
    private var context: Ctx { !gameMode ? .menu : (inCar ? .car : .foot) }

    private var movieHidden: Bool { movie && Date() > showDuringMovieUntil }

    private func visible(_ b: Button) -> Bool {
        if padConnected { return false }
        let c = context
        let here = !b.ctx.intersection(c).isEmpty
            || (b.ctx.contains(.more) && c == .foot && moreOpen)
            || (b.ctx.contains(.weap) && (c == .foot || c == .car) && weaponOpen)
        return here && !movieHidden
    }

    @objc private func tick() {
        if let parent = superview {  // SDL re-adds its view controller's view over us (ShellHooks.swift)
            if parent.subviews.last !== self {
                parent.bringSubviewToFront(self)
                NSLog("m2 overlay: raised above %@", String(describing: type(of: parent.subviews[parent.subviews.count - 2])))
            }
            if frame != parent.bounds { frame = parent.bounds }
        }
        let s = Int(m2_game_state())
        let before = context, wasHidden = movieHidden
        stateKnown = s & 8 != 0
        let player = s & 1 != 0
        if stateKnown && player != lastPlayer {
            lastPlayer = player
            gameMode = player  // into a mission: game controls; back to the menus: menu controls
        }
        inCar = stateKnown ? s & 2 != 0 : manualCar
        movie = s & 4 != 0
        if context != before {
            moreOpen = false
            weaponOpen = false
            for b in buttons where b.touch != nil && !visible(b) { release(b) }
            if !gameMode, stickTouch != nil { releaseStick() }
            if inCar && stickRun { setRun(stick: false, button: runButtonHeld) }
        }
        if !padConnected && padInUse() {
            padConnected = true
            releaseAll()
            setNeedsDisplay()
        }
        var stats = [CChar](repeating: 0, count: 512)
        if m2_stats_text(&stats, Int32(stats.count)) > 0 {
            let text = String(cString: stats)
            if text != fpsLabel.text {
                fpsLabel.text = text
                let size = fpsLabel.sizeThatFits(CGSize(width: bounds.width - 16, height: 200))
                fpsLabel.frame = CGRect(x: safeAreaInsets.left + 8, y: safeAreaInsets.top + 4, width: size.width, height: size.height)
            }
            fpsLabel.isHidden = false
        }
        if context != before || wasHidden != movieHidden { setNeedsDisplay() }
        // The game owns the main thread and turns the run loop only through SDL_PumpEvents, with a zero timeout: the
        // run loop never gets to the point where Core Animation commits, so UIKit changes (the buttons, the label)
        // never reach the screen. Commit them here, from the display link.
        CATransaction.flush()
    }

    // ---- input to the host ----
    private func key(_ sc: Int, _ down: Bool) { m2_key(Int32(sc), down ? 1 : 0) }

    private func mouseButton(_ button: Int, _ down: Bool, at p: CGPoint) {
        m2_mouse_button(Int32(button), down ? 1 : 0, Float(p.x), Float(p.y))
    }

    private func press(_ b: Button, _ t: UITouch) {
        b.touch = t
        haptic.impactOccurred()
        if b.isRowToggle {  // ЕЩЁ / ОРУЖИЕ: open their row, close the other
            let weapons = b.label == "ОРУЖИЕ"
            weaponOpen = weapons && !weaponOpen
            moreOpen = !weapons && !moreOpen
            return
        }
        if b.ctx.contains(.weap) { weaponOpen = false }
        if b.key == SC.f && !stateKnown { manualCar.toggle() }  // the game cannot tell: guess
        if b.mouse != 0 { mouseButton(b.mouse, true, at: lookLast) }
        else if b.key == SC.lshift { setRun(stick: stickRun, button: true) }
        else { key(b.key, true) }
    }

    private func release(_ b: Button) {
        b.touch = nil
        if b.isRowToggle { return }
        if b.key == SC.escape && gameMode {  // the pause menu opens: menu controls
            key(b.key, false)
            releaseAll()
            gameMode = false
            return
        }
        if b.key == SC.f && !stateKnown { inCar = manualCar }
        if b.mouse != 0 { mouseButton(b.mouse, false, at: lookLast) }
        else if b.key == SC.lshift { setRun(stick: stickRun, button: false) }
        else { key(b.key, false) }
    }

    private func setRun(stick: Bool, button: Bool) {
        stickRun = stick
        runButtonHeld = button
        let want = stickRun || runButtonHeld
        if want != shiftDown {
            shiftDown = want
            key(SC.lshift, want)
        }
    }

    private func updateStick(_ p: CGPoint) {
        var dx = p.x - stickCenter.x, dy = p.y - stickCenter.y
        let len = (dx * dx + dy * dy).squareRoot()
        if len > stickR { dx *= stickR / len; dy *= stickR / len }
        knob = CGPoint(x: stickCenter.x + dx, y: stickCenter.y + dy)
        let dead = stickR * 0.3
        let want = [dy < -dead, dx < -dead, dy > dead, dx > dead]
        let keys = [SC.w, SC.a, SC.s, SC.d]
        for i in 0..<4 where want[i] != dirDown[i] {
            dirDown[i] = want[i]
            key(keys[i], want[i])
        }
        // pushed to the rim (with hysteresis): sprint, as with Shift held; not in a car, where Shift looks back
        let run = autoRun && !inCar && stickTouch != nil && len > stickR * (stickRun ? 0.85 : 0.95)
        if run != stickRun { setRun(stick: run, button: runButtonHeld) }
    }

    private func releaseStick() {
        stickTouch = nil
        updateStick(stickCenter)
        stickCenter = stickHome
        knob = stickHome
    }

    private func releaseAll() {
        for b in buttons where b.touch != nil { release(b) }
        if stickTouch != nil { releaseStick() }
        setRun(stick: false, button: false)
        if lookTouch != nil && !gameMode && mouseDown { mouseButton(Mouse.left, false, at: lookLast); mouseDown = false }
        lookTouch = nil
    }

    // ---- touches ----
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if padConnected { padConnected = false }  // the screen is touched: the touch controls are back
        if movie { showDuringMovieUntil = Date().addingTimeInterval(3); setNeedsDisplay() }
        for t in touches {
            let p = t.location(in: self)
            if let b = buttons.first(where: { visible($0) && $0.touch == nil && $0.hit(p) }) {
                press(b, t)
            } else if gameMode && !padConnected && stickTouch == nil && p.x < bounds.width * 0.4 {
                stickTouch = t
                stickCenter = p  // the stick appears under the thumb
                knob = p
                updateStick(p)
            } else if lookTouch == nil {
                lookTouch = t
                lookLast = p
                if !gameMode {  // menus: the finger is the cursor, a touch is a click
                    m2_mouse_move(Float(p.x), Float(p.y), 0)
                    mouseButton(Mouse.left, true, at: p)
                    mouseDown = true
                }
            }
        }
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if t === stickTouch {
                updateStick(p)
            } else if t === lookTouch {
                if gameMode {
                    let g = 1.5 * camGain
                    m2_mouse_move(Float((p.x - lookLast.x) * g), Float((p.y - lookLast.y) * g * (invertY ? -1 : 1)), 1)
                } else {
                    m2_mouse_move(Float(p.x), Float(p.y), 0)
                }
                lookLast = p
            }
        }
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if let b = buttons.first(where: { $0.touch === t }) {
                release(b)
            } else if t === stickTouch {
                releaseStick()
            } else if t === lookTouch {
                if mouseDown { mouseButton(Mouse.left, false, at: lookLast); mouseDown = false }
                lookTouch = nil
            }
        }
        setNeedsDisplay()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }

    // ---- drawing ----
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let ink = UIColor(red: 0.90, green: 0.86, blue: 0.78, alpha: 1)
        let opacity = CGFloat(defaults.object(forKey: "opacity") as? Double ?? 0.55)
        for b in buttons where visible(b) {
            let pressed = b.touch != nil
            let r = CGRect(x: b.center.x - b.r, y: b.center.y - b.r, width: b.r * 2, height: b.r * 2)
            c.setFillColor(UIColor(white: 0, alpha: (pressed ? 0.55 : 0.30) * opacity * 1.6).cgColor)
            c.fillEllipse(in: r)
            c.setStrokeColor(ink.withAlphaComponent(pressed ? 1 : opacity).cgColor)
            c.setLineWidth(pressed ? 2.5 : 1.5)
            c.strokeEllipse(in: r.insetBy(dx: 1, dy: 1))
            let font = UIFont.systemFont(ofSize: max(7, min(11, b.r * 0.42)), weight: .semibold)
            let text = NSAttributedString(string: b.label, attributes: [
                .font: font, .foregroundColor: ink.withAlphaComponent(pressed ? 1 : opacity + 0.2)])
            let size = text.size()
            text.draw(at: CGPoint(x: b.center.x - size.width / 2, y: b.center.y - size.height / 2))
        }
        if gameMode && !padConnected && !movieHidden {
            let base = CGRect(x: stickCenter.x - stickR, y: stickCenter.y - stickR, width: stickR * 2, height: stickR * 2)
            c.setStrokeColor(ink.withAlphaComponent(opacity * 0.8).cgColor)
            c.setLineWidth(1.5)
            c.strokeEllipse(in: base)
            let k: CGFloat = 26
            c.setFillColor(ink.withAlphaComponent(stickTouch != nil ? 0.6 : opacity * 0.5).cgColor)
            c.fillEllipse(in: CGRect(x: knob.x - k, y: knob.y - k, width: k * 2, height: k * 2))
        }
    }
}
