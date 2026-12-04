// Touch controls over the game, after the Android build (android/java/com/mafia2re/game/TouchControls.java): the same
// keys and places, with icons, and the set of buttons follows what is on screen:
//   movie      a skip button (Enter, then Esc if the movie still plays)
//   menus      arrows, OK (Enter), back (Esc), "to the game" once a mission runs; a tap clicks where the finger is,
//              a drag moves the game's cursor like a trackpad
//   map        a drag moves the map (the game's own left-button drag), a pinch zooms (the mouse wheel), a double
//              tap sets the marker at the cross in the middle (Enter); marker / zoom / back buttons
//   on foot    stick on the left, camera on the right, fire/aim/action/jump/... on the right
//   in a car   pedals, handbrake, horn, exit, radio, ...
// Buttons are layers made once; a press only changes a layer's colour, so the game's main thread (which also runs
// UIKit here) does no drawing work per touch. The game turns the run loop with a zero timeout, so changes are
// committed explicitly (CATransaction.flush) after every touch and tick.
import CoreHaptics
import GameController
import UIKit

final class TouchOverlay: UIView {
    static weak var shared: TouchOverlay?

    // SDL scancodes (SDL_scancode.h)
    enum SC {
        static let a = 4, c = 6, d = 7, e = 8, f = 9, h = 11, l = 15, m = 16, q = 20, r = 21, s = 22, w = 26, one = 30
        static let capsLock = 57
        static let enter = 40, escape = 41, backspace = 42, space = 44, period = 55
        static let right = 79, left = 80, down = 81, up = 82
        static let kp2 = 90, kp4 = 92, kp6 = 94, kp8 = 96
        static let lctrl = 224, lshift = 225
    }
    enum Mouse { static let left = 1, middle = 2, right = 3 }

    struct Ctx: OptionSet {
        let rawValue: Int
        static let foot = Ctx(rawValue: 1), car = Ctx(rawValue: 2), menu = Ctx(rawValue: 4)
        static let more = Ctx(rawValue: 8), weap = Ctx(rawValue: 16), movie = Ctx(rawValue: 32)
        static let inMission = Ctx(rawValue: 64)  // with .menu: only while a mission runs (the pause menu)
        static let fight = Ctx(rawValue: 128)     // on foot with no weapon in hand: fists
        static let scene = Ctx(rawValue: 256)     // with .menu: the game holds the controls (scripted scene, shop)
        static let edit = Ctx(rawValue: 512)      // the layout editor's own buttons
        static let shop = Ctx(rawValue: 32768)    // with .menu: a shop's menu (left with Backspace, not Esc)
        static let carKeys = Ctx(rawValue: 16384) // in a car with "buttons" steering: pedals and left/right
        static let lockpick = Ctx(rawValue: 65536) // the lock-pin minigame: W / S move the pin, E fixes it
        static let map = Ctx(rawValue: 131072)     // with .menu: the map screen (m2_script.cpp MapBits): gestures
    }

    enum Action {
        case key(Int), mouse(Int), moreRow, weaponRow, skip, toGame, pause, wheel(Int), toMenu
        case sceneSkip, editStart, editSet, editReset, editDone
    }

    final class Button {
        let symbol: String, caption: String
        let action: Action
        let fromRight: Bool, fromBottom: Bool
        var dx: CGFloat, dy: CGFloat, radius: CGFloat  // scaled once by the launcher's button size
        let ctx: Ctx
        var center = CGPoint.zero
        var touch: UITouch?
        var latched = false  // a toggle that is on (aim, run): drawn pressed, its key/button held
        var isToggle: Bool { caption == "Прицел" || caption == "Бег" }
        var saveKey: String { "pos|\(symbol)|\(caption)|\(ctx.rawValue)" }
        let layer = CAShapeLayer()
        let icon = CALayer()
        let text = CATextLayer()
        init(_ symbol: String, _ caption: String, _ action: Action, right: Bool, _ dx: CGFloat, bottom: Bool,
             _ dy: CGFloat, _ radius: CGFloat, _ ctx: Ctx) {
            self.symbol = symbol; self.caption = caption; self.action = action
            self.fromRight = right; self.dx = dx; self.fromBottom = bottom; self.dy = dy; self.radius = radius
            self.ctx = ctx
        }
        func hit(_ p: CGPoint) -> Bool {
            let x = p.x - center.x, y = p.y - center.y
            return x * x + y * y <= radius * radius * 1.4
        }
        var isKey: Int? { if case .key(let k) = action { return k } else { return nil } }
    }

    // Places in points from a corner, as the Android layout's dp offsets (TouchControls.buttons).
    private let buttons: [Button] = [
        // top row, on foot / in a car
        Button("pause.fill", "Пауза", .pause, right: true, 92, bottom: false, 34, 18, [.foot, .fight, .car]),
        Button("map.fill", "Карта", .key(SC.m), right: true, 136, bottom: false, 34, 18, [.foot, .fight, .car]),
        Button("arrow.triangle.swap", "Оружие", .wheel(-1), right: true, 180, bottom: false, 34, 18, [.foot, .fight, .car]),
        Button("ellipsis", "Ещё", .moreRow, right: true, 224, bottom: false, 34, 18, [.foot, .fight]),
        // menu controls by hand: shops, wardrobe, garage and other screens the game shows without pausing
        Button("list.bullet", "Меню", .toMenu, right: true, 268, bottom: false, 34, 18, [.foot, .fight]),
        Button("list.bullet", "Меню", .toMenu, right: true, 356, bottom: false, 34, 18, .car),
        // the "more" row
        Button("flame.fill", "Граната", .key(SC.one), right: true, 224, bottom: false, 92, 18, .more),
        Button("camera.metering.center.weighted", "Камера", .mouse(Mouse.middle), right: true, 92, bottom: false, 92, 18, .more),
        Button("arrow.down.to.line", "Присесть", .key(SC.c), right: true, 180, bottom: false, 92, 18, .more),
        Button("figure.run", "Бег", .key(SC.lshift), right: true, 136, bottom: false, 92, 18, .more),
        Button("arrow.uturn.left", "Пред.", .wheel(1), right: true, 268, bottom: false, 92, 18, .more),
        Button("square.grid.2x2.fill", "Группы", .weaponRow, right: true, 312, bottom: false, 92, 18, .more),
        // holster (H) and walk / run (Caps Lock), from the game's own key table
        Button("hand.raised.slash.fill", "Убрать оружие", .key(SC.h), right: true, 356, bottom: false, 92, 18, .more),
        Button("figure.walk", "Шаг", .key(SC.capsLock), right: true, 400, bottom: false, 92, 18, .more),
        // on foot
        Button("burst.fill", "Огонь / удар", .mouse(Mouse.left), right: true, 66, bottom: true, 66, 34, [.foot, .fight]),
        Button("scope", "Прицел", .mouse(Mouse.right), right: true, 164, bottom: true, 60, 24, .foot),
        Button("hand.raised.fill", "Действие", .key(SC.e), right: true, 136, bottom: true, 136, 23, .foot),
        Button("arrow.up", "Прыжок / лезть", .key(SC.space), right: true, 62, bottom: true, 162, 23, .foot),
        Button("car.fill", "Сесть", .key(SC.f), right: true, 240, bottom: true, 104, 20, [.foot, .fight]),
        Button("shield.lefthalf.filled", "Укрытие", .key(SC.lctrl), right: true, 182, bottom: true, 200, 20, .foot),
        Button("arrow.triangle.2.circlepath", "Перезарядка", .key(SC.r), right: true, 96, bottom: true, 236, 18, .foot),
        // the game's "break" (smash a window, Q): only while its HUD offers it (m2_script.cpp ReadHudActions, 4096)
        Button("hammer.fill", "Разбить", .key(SC.q), right: true, 238, bottom: true, 32, 20, .foot),
        // fists (no weapon in hand): light and heavy punch, dodge
        Button("bolt.fill", "Сильный удар", .mouse(Mouse.right), right: true, 164, bottom: true, 60, 26, .fight),
        // the game's fist-fight keys (Options > Controls): dodge Space, taunt E
        Button("figure.walk.motion", "Уклониться", .key(SC.space), right: true, 62, bottom: true, 162, 23, .fight),
        Button("face.smiling.inverse", "Насмешка", .key(SC.e), right: true, 136, bottom: true, 136, 23, .fight),
        // in a car
        Button("parkingsign", "Ручник", .key(SC.space), right: true, 136, bottom: true, 140, 23, .car),
        Button("door.left.hand.open", "Выйти", .key(SC.f), right: true, 240, bottom: true, 110, 20, .car),
        Button("megaphone.fill", "Сигнал", .key(SC.e), right: true, 58, bottom: true, 166, 20, .car),
        Button("gauge.with.dots.needle.33percent", "Лимит", .key(SC.l), right: true, 312, bottom: false, 34, 18, .car),
        // pedals under the right thumb: gas in the corner, brake beside it
        Button("chevron.up.2", "Газ", .key(SC.w), right: true, 66, bottom: true, 66, 34, .carKeys),
        Button("chevron.down.2", "Тормоз", .key(SC.s), right: true, 164, bottom: true, 60, 27, .carKeys),
        Button("arrowshape.left.fill", "Влево", .key(SC.a), right: false, 80, bottom: true, 90, 36, .carKeys),
        Button("arrowshape.right.fill", "Вправо", .key(SC.d), right: false, 180, bottom: true, 90, 36, .carKeys),
        Button("burst.fill", "Стрелять", .mouse(Mouse.left), right: true, 150, bottom: true, 212, 19, .car),
        Button("video.fill", "Вид", .mouse(Mouse.middle), right: true, 224, bottom: false, 34, 18, .car),
        Button("radio.fill", "Радио", .key(SC.period), right: true, 268, bottom: false, 34, 18, .car),
        Button("eye.fill", "Взгляд назад", .key(SC.lshift), right: true, 250, bottom: true, 36, 18, .car),
        // weapon row (the game's numpad weapon groups)
        Button("scope", "Винтовки", .key(SC.kp2), right: true, 224, bottom: false, 150, 20, .weap),
        Button("hand.raised.fill", "Кулаки", .key(SC.kp4), right: true, 180, bottom: false, 150, 20, .weap),
        Button("p.circle.fill", "Пистолеты", .key(SC.kp6), right: true, 136, bottom: false, 150, 20, .weap),
        Button("a.circle.fill", "Автоматы", .key(SC.kp8), right: true, 92, bottom: false, 150, 20, .weap),
        // menus: arrows on the left, OK and back on the right
        Button("chevron.up", "Вверх", .key(SC.up), right: false, 110, bottom: true, 178, 27, .menu),
        Button("chevron.down", "Вниз", .key(SC.down), right: false, 110, bottom: true, 62, 27, .menu),
        Button("chevron.left", "Влево", .key(SC.left), right: false, 52, bottom: true, 120, 27, .menu),
        Button("chevron.right", "Вправо", .key(SC.right), right: false, 168, bottom: true, 120, 27, .menu),
        Button("checkmark", "OK", .key(SC.enter), right: true, 70, bottom: true, 80, 32, .menu),
        Button("arrow.uturn.backward", "Назад", .key(SC.escape), right: true, 150, bottom: true, 54, 23, .menu),
        // a shop's menu: the game leaves it with Backspace (Esc would open the pause menu over it)
        Button("arrow.uturn.backward", "Выйти", .key(SC.backspace), right: true, 150, bottom: true, 54, 23, .shop),
        // picking a lock (m2_script.cpp LockpickBits): the game's own keys for the pin
        Button("chevron.up", "Вверх (W)", .key(SC.w), right: false, 110, bottom: true, 178, 30, .lockpick),
        Button("chevron.down", "Вниз (S)", .key(SC.s), right: false, 110, bottom: true, 62, 30, .lockpick),
        Button("lock.fill", "Зафиксировать", .key(SC.e), right: true, 70, bottom: true, 80, 34, .lockpick),
        Button("xmark", "Отмена", .key(SC.backspace), right: true, 170, bottom: true, 54, 22, .lockpick),
        Button("play.fill", "В игру", .toGame, right: true, 70, bottom: false, 40, 22, [.menu, .inMission]),
        // the map: the game sets its marker at the cross in the middle with Enter; the wheel zooms
        Button("mappin.and.ellipse", "Маркер", .key(SC.enter), right: true, 70, bottom: true, 80, 32, .map),
        Button("plus.magnifyingglass", "Ближе", .wheel(2), right: false, 52, bottom: true, 150, 25, .map),
        Button("minus.magnifyingglass", "Дальше", .wheel(-2), right: false, 52, bottom: true, 76, 25, .map),
        // the game holds the controls (scripted scene, shop menu): the menu set plus a skip
        Button("forward.end.fill", "Пропустить", .sceneSkip, right: true, 74, bottom: true, 64, 34, .scene),
        Button("list.bullet", "Меню", .toMenu, right: true, 70, bottom: false, 40, 18, .scene),
        // layout editor: entered from the menus
        Button("slider.horizontal.3", "Правка кнопок", .editStart, right: false, 60, bottom: false, 96, 22, .menu),
        Button("rectangle.stack.fill", "Набор", .editSet, right: false, 330, bottom: true, 44, 22, .edit),
        Button("arrow.counterclockwise", "Сброс", .editReset, right: false, 400, bottom: true, 44, 22, .edit),
        Button("checkmark", "Готово", .editDone, right: false, 470, bottom: true, 44, 22, .edit),
        // movies
        Button("forward.end.fill", "Пропустить", .skip, right: true, 74, bottom: true, 64, 34, .movie),
    ]

    // settings (UserDefaults)
    private let defaults = UserDefaults.standard
    private var camGain: CGFloat { CGFloat(defaults.object(forKey: "camGain") as? Double ?? 1.0) }
    private var invertY: Bool { defaults.bool(forKey: "invertY") }
    private var autoRun: Bool { defaults.object(forKey: "autoRun") as? Bool ?? true }
    private var opacity: CGFloat { CGFloat(defaults.object(forKey: "opacity") as? Double ?? 0.6) }
    private var labels: Bool { defaults.object(forKey: "labels") as? Bool ?? true }
    private var vibration: Bool { defaults.object(forKey: "vibration") as? Bool ?? true }
    // the game's gamepad rumble (m2_feel.cpp), on the Taptic Engine

    // situation (m2_game_state)
    private var gameMode = false, inCar = false, manualCar = false, stateKnown = false, lastPlayer = false
    private var lastPaused = false
    private var lockedSince: Date?
    private var locked = false, unarmed = false, fighting = false, shopMenu = false, lockpicking = false, mapOpen = false
    // what the game's own HUD offers right now (m2_script.cpp ReadHudActions): use/open, enter a car, climb
    private var canAct = false, canEnter = false, canClimb = false, canBreak = false
    private var contextual: Bool { defaults.object(forKey: "contextActions") as? Bool ?? true }
    private var carButtons: Bool { defaults.integer(forKey: "carControl") == 1 }
    // layout editor
    private var editing = false, editSet = 0
    private var dragButton: Button?, dragTouch: UITouch?, dragStick = false
    private static let editSets: [(Ctx, String)] = [(.foot, "Пешком с оружием"), (.fight, "Драка"), (.car, "Машина"), (.menu, "Меню")]
    private var movie = false, moreOpen = false, weaponOpen = false
    private var padConnected = false

    // stick
    private let stickR: CGFloat = 62
    private var stickHome = CGPoint.zero, stickCenter = CGPoint.zero
    private var stickTouch: UITouch?
    private var dirDown = [false, false, false, false]  // W A S D
    private var stickHoldUntil = Date.distantPast
    // fingers still on the glass, for picking them up again after the controls changed under them (adoptOrphans)
    private var liveTouches = Set<UITouch>()
    private var orphaned = Set<UITouch>()     // fingers still down whose game button or stick was taken away
    private var exitHeld = Set<UITouch>()     // fingers on the pedals when Выйти was tapped: left alone until lifted
    private var lastInCar = false
    private var pauseAskedAt = Date.distantPast
    private var stickRun = false, runButtonHeld = false, shiftDown = false
    private let stickBase = CAShapeLayer(), stickKnob = CAShapeLayer()
    // camera / menu trackpad
    private var lookTouch: UITouch?
    private var lookLast = CGPoint.zero, lookStart = CGPoint.zero
    private var lookStartTime = Date.distantPast
    private var lookMoved = false
    // the map: one finger drags it (left button held), two pinch (wheel steps), a double tap sets the marker
    private var mapDragging = false
    private var pinchTouch: UITouch?
    private var pinchDist: CGFloat = 0
    private var lastMapTap = Date.distantPast

    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let fpsLabel = UILabel()
    private var link: CADisplayLink?
    private var shownCtx: Ctx = []

    private static let ink = UIColor(red: 0.93, green: 0.89, blue: 0.80, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = CGFloat(min(1.5, max(0.7, defaults.object(forKey: "btnScale") as? Double ?? 1.0)))
        for b in buttons {
            b.radius *= scale
            b.dx *= scale
            b.dy *= scale
            makeLayers(b)
        }
        stickBase.fillColor = UIColor(white: 0, alpha: 0.18).cgColor
        stickBase.strokeColor = Self.ink.withAlphaComponent(0.5).cgColor
        stickBase.lineWidth = 1.5
        stickBase.path = UIBezierPath(ovalIn: CGRect(x: -stickR, y: -stickR, width: stickR * 2, height: stickR * 2)).cgPath
        stickKnob.fillColor = Self.ink.withAlphaComponent(0.45).cgColor
        stickKnob.path = UIBezierPath(ovalIn: CGRect(x: -26, y: -26, width: 52, height: 52)).cgPath
        layer.addSublayer(stickBase)
        layer.addSublayer(stickKnob)
        CATransaction.commit()
        fpsLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        fpsLabel.textColor = UIColor(white: 1, alpha: 0.92)
        fpsLabel.numberOfLines = 0
        fpsLabel.backgroundColor = UIColor(white: 0, alpha: 0.45)
        fpsLabel.isHidden = true  // shown once the host has statistics (setting stats)
        fpsLabel.isUserInteractionEnabled = false
        addSubview(fpsLabel)
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30)
        link?.add(to: .main, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(padsChanged),
                                               name: .GCControllerDidDisconnect, object: nil)
        haptic.prepare()
        // the app going inactive (a call, Control Center, the app switcher) takes the touches with it: everything up,
        // on our side and in the game, so nothing is held when play resumes
        NotificationCenter.default.addObserver(self, selector: #selector(appInactive),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        applyVisibility(force: true)
    }

    // The game's pad rumble (m2_feel.cpp: two motors and hits) to the Taptic Engine (Rumble, below), every tick.
    // Silent and cleared while the game stands (menus, pause), on the map, in movies, in the layout editor, with a
    // pad in use (the game rumbles the pad itself) or with vibration off.
    private func playRumble() {
        let live = vibration && !padConnected && gameMode && !movie && !mapOpen && !editing
        var low: Float = 0, high: Float = 0, tap: Float = 0, sharp: Float = 0
        if live {
            m2_rumble_motors(&low, &high)
            if m2_rumble_tap(&tap, &sharp) == 0 { tap = 0 }
        } else {
            m2_rumble_clear()
        }
        Rumble.shared.update(low: low, high: high, tap: tap, tapSharpness: sharp, gain: live ? 1 : 0)
    }

    /// The launcher's test (ShellHooks.swift: TouchOverlay.rumble(strength: 0.9)).
    static func rumble(strength k: Float) { Rumble.shared.test(k) }

    private func note(_ s: String) { s.withCString { m2_log($0) } }

    @objc private func appInactive() {
        releaseAll()
        heldKeys.removeAll()
        m2_release_all()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func makeLayers(_ b: Button) {
        let r = b.radius
        b.layer.path = UIBezierPath(ovalIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)).cgPath
        b.layer.lineWidth = 1.5
        b.layer.bounds = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
        let side = r * 1.05
        let cfg = UIImage.SymbolConfiguration(pointSize: side, weight: .semibold)
        if let img = UIImage(systemName: b.symbol, withConfiguration: cfg)?
            .withTintColor(Self.ink, renderingMode: .alwaysOriginal) {
            let fit = min(side / img.size.width, side / img.size.height, 1)
            let w = img.size.width * fit, h = img.size.height * fit
            // SF Symbols have no bitmap of their own (cgImage is nil): draw one, tinted
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = UIScreen.main.scale
            let bitmap = UIGraphicsImageRenderer(size: img.size, format: fmt).image { _ in
                img.draw(in: CGRect(origin: .zero, size: img.size))
            }
            b.icon.contents = bitmap.cgImage
            b.icon.contentsScale = bitmap.scale
            b.icon.contentsGravity = .resizeAspect
            b.icon.frame = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            b.layer.addSublayer(b.icon)
        }
        // every button says what it is, under its circle (launcher setting "labels"); OK is its own caption
        if !b.caption.isEmpty && b.caption != "OK" && (labels || b.icon.contents == nil) {
            b.text.string = b.caption
            b.text.fontSize = 8.5
            b.text.font = UIFont.systemFont(ofSize: 8.5, weight: .bold)
            b.text.alignmentMode = .center
            b.text.foregroundColor = Self.ink.cgColor
            b.text.contentsScale = UIScreen.main.scale
            b.text.shadowColor = UIColor.black.cgColor
            b.text.shadowOpacity = 1
            b.text.shadowRadius = 1.5
            b.text.shadowOffset = .zero
            b.text.frame = CGRect(x: -40, y: b.icon.contents == nil ? -6 : r + 1, width: 80, height: 12)
            b.layer.addSublayer(b.text)
        }
        b.layer.isHidden = true
        layer.addSublayer(b.layer)
        paint(b)
    }

    private func paint(_ b: Button) {
        let pressed = b.touch != nil || b.latched
        let o = opacity
        b.layer.fillColor = UIColor(white: 0, alpha: pressed ? 0.6 : 0.32 * o + 0.1).cgColor
        b.layer.strokeColor = Self.ink.withAlphaComponent(pressed ? 1 : o).cgColor
        b.layer.lineWidth = pressed ? 2.5 : 1.5
        b.icon.opacity = Float(pressed ? 1 : min(1, o + 0.3))
        b.layer.setAffineTransform(pressed ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity)
    }

    @objc private func padsChanged() {
        if padConnected && GCController.controllers().isEmpty { padConnected = false; applyVisibility(force: true) }
    }

    // A listed controller is not proof of one in the hand (iOS lists a "Gamepad MFi" with none connected): the touch
    // controls hide once a controller is actually used and come back at the next touch.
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for b in buttons {
            let x = b.fromRight ? w - inset.right - b.dx : inset.left + b.dx
            let y = b.fromBottom ? h - inset.bottom - b.dy : inset.top + b.dy
            b.center = CGPoint(x: x, y: y)
            if let f = defaults.array(forKey: b.saveKey) as? [Double], f.count == 2 {  // moved in the layout editor
                b.center = CGPoint(x: CGFloat(f[0]) * w, y: CGFloat(f[1]) * h)
            }
            b.layer.position = b.center
        }
        stickHome = CGPoint(x: inset.left + 140, y: h - inset.bottom - 118)
        if let f = defaults.array(forKey: "pos|stick") as? [Double], f.count == 2 {  // moved in the layout editor
            stickHome = CGPoint(x: CGFloat(f[0]) * w, y: CGFloat(f[1]) * h)
        }
        if stickTouch == nil { stickCenter = stickHome; placeStick(knob: stickHome) }
        CATransaction.commit()
        placeLabel()
    }

    private func placeLabel() {
        // right of the radar (top left, m2_script.cpp ApplyRadarCorner ends at ~19 % of the width): over it, the
        // statistics hid the minimap
        let x = max(safeAreaInsets.left + 8, bounds.width * 0.21)
        let fit = fpsLabel.sizeThatFits(CGSize(width: max(120, bounds.width * 0.62 - x), height: 200))
        fpsLabel.frame = CGRect(x: x, y: safeAreaInsets.top + 6, width: fit.width, height: fit.height)
    }

    private func placeStick(knob: CGPoint) {
        stickBase.position = stickCenter
        stickKnob.position = knob
    }

    // ---- situation ----
    private var context: Ctx {
        if editing { return Self.editSets[editSet].0 }
        if movie { return .movie }
        if !gameMode || mapOpen {
            var c: Ctx = lastPlayer ? [.menu, .inMission] : .menu
            if mapOpen { c.insert(.map) }
            return c
        }
        if lockpicking { return .lockpick }  // the lock-pin minigame (the controls may be reported locked meanwhile)
        if shopMenu { return [.menu, .shop] }  // a shop's menu: arrows, OK, leave
        if locked { return .scene }  // the game holds the controls (scripted scene): skip only
        if inCar { return .car }
        return fighting ? .fight : .foot
    }
    private func onFoot(_ c: Ctx) -> Bool { c == .foot || c == .fight }

    private func visible(_ b: Button) -> Bool {
        let c = context
        if editing {
            if b.ctx.contains(.edit) { return true }
            if b.ctx.contains(.more) { return onFoot(c) }
            if b.ctx.contains(.weap) || b.ctx.contains(.inMission) || b.ctx.contains(.scene) || b.ctx.contains(.movie) || b.ctx.contains(.shop) || b.ctx.contains(.lockpick) { return false }
            if case .editStart = b.action { return false }
            if b.ctx.contains(.carKeys) { return c == .car && carButtons }
            return !b.ctx.intersection(c).isEmpty
        }
        if padConnected || b.ctx.contains(.edit) { return false }
        if c.contains(.movie) { return b.ctx.contains(.movie) }
        if b.ctx.contains(.inMission) { return c.contains(.inMission) }
        if b.ctx.contains(.scene) { return c.contains(.scene) }
        if b.ctx.contains(.shop) { return c.contains(.shop) }
        if c == .lockpick || b.ctx.contains(.lockpick) { return c == .lockpick && b.ctx.contains(.lockpick) }
        if b.ctx.contains(.map) { return c.contains(.map) }
        if c.contains(.map), b.ctx == .menu {  // the map: gestures instead of the arrows and OK; back stays
            if case .key(let k) = b.action, k == SC.escape { return true }
            return false
        }
        if c.contains(.shop), case .key(let k) = b.action, k == SC.escape { return false }
        if case .editStart = b.action, c.contains(.shop) { return false }
        if b.ctx.contains(.carKeys) { return c == .car && carButtons }
        if b.ctx.contains(.more) { return onFoot(c) && moreOpen }
        if b.ctx.contains(.weap) { return onFoot(c) && moreOpen && weaponOpen }
        // "Действие" and "Сесть" only while the game offers them (a held button stays); the launcher's switch
        // "contextActions" shows them always.
        if contextual && onFoot(c) && b.touch == nil {
            if b.caption == "Действие" && !canAct { return false }
            if b.caption == "Сесть" && !canEnter { return false }
            if b.caption == "Разбить" && !canBreak { return false }
        }
        if case .editStart = b.action { return c.contains(.menu) && !c.contains(.scene) }
        return !b.ctx.intersection(c.subtracting([.inMission, .scene, .shop])).isEmpty
    }

    private func applyVisibility(force: Bool = false) {
        let c = context
        let key = Ctx(rawValue: c.rawValue | (moreOpen ? 1024 : 0) | (weaponOpen ? 2048 : 0) | (padConnected ? 4096 : 0)
                                | (editing ? 8192 : 0))
        if !force && key == shownCtx { return }
        shownCtx = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for b in buttons { b.layer.isHidden = !visible(b) }
        let stickShown = !padConnected && (onFoot(c) || (c == .car && !carButtons))
        stickBase.isHidden = !stickShown
        stickKnob.isHidden = !stickShown
        CATransaction.commit()
    }

    @objc private func tick() {
        if let parent = superview {  // SDL re-adds its view controller's view over us (ShellHooks.swift)
            if parent.subviews.last !== self {
                parent.bringSubviewToFront(self)
                // SDL's view takes no touches: one that began on it while it was on top was lost to the overlay
                for v in parent.subviews where v !== self { v.isUserInteractionEnabled = false }
            }
            if frame != parent.bounds { frame = parent.bounds }
        }
        reapLostTouches()
        resyncKeys()
        playRumble()
        if stickHoldUntil != .distantPast && Date() >= stickHoldUntil {  // the stick acts again where the thumb is
            stickHoldUntil = .distantPast
            if let st = stickTouch { updateStick(st.location(in: self)) }
            if !inCar { adoptOrphans() }  // on foot: the thumb on the stick walks again (never the pedals after Выйти)
        }
        let s = Int(m2_game_state())
        let before = context
        stateKnown = s & 8 != 0
        let player = s & 1 != 0
        if stateKnown && player != lastPlayer {
            lastPlayer = player
            gameMode = player  // into a mission: game controls; back to the main menu: menu controls
            pauseAskedAt = .distantPast
        }
        inCar = stateKnown ? s & 2 != 0 : manualCar
        if inCar != lastInCar {  // into or out of a car: the stick from before must not steer on its own
            lastInCar = inCar
            stickHoldUntil = .distantPast
            if let st = stickTouch {
                if inCar && carButtons { releaseStick() }  // no stick in the car: the finger may land on ← / →
                else { stickCenter = st.location(in: self); updateStick(stickCenter) }  // neutral where the thumb is
            }
        }
        movie = s & 4 != 0
        // The game also locks the controls for a moment inside fights (grabs, finishing moves): only a lock that
        // lasts a second is a scripted scene. Showing the skip set at once took the punch button away mid-fight.
        if player && s & 64 != 0 {
            if lockedSince == nil { lockedSince = Date() }
            // a moving car (262144) keeps its pedals a little longer: a short scripted lock while driving
            locked = Date().timeIntervalSince(lockedSince!) > ((inCar && s & 262144 != 0) ? 3.0 : 1.0)
        } else {
            lockedSince = nil
            locked = false
        }
        unarmed = s & 256 != 0
        fighting = s & 512 != 0
        shopMenu = player && s & 16384 != 0
        lockpicking = player && s & 65536 != 0
        mapOpen = s & 131072 != 0
        let act = s & 1024 != 0, enter = s & 2048 != 0, climb = s & 8192 != 0, brk = s & 4096 != 0
        if enter && !defaults.bool(forKey: "seenEnterCar") { defaults.set(true, forKey: "seenEnterCar") }
        if act != canAct || enter != canEnter || climb != canClimb || brk != canBreak {
            canAct = act; canEnter = enter; canClimb = climb; canBreak = brk
            applyVisibility(force: true)
        }
        // a hot phone lowers its clocks: hold a rate it can keep (d3d9.cpp paces to it)
        // (launcher switch "thermalCap": off leaves the rate alone)
        if defaults.object(forKey: "thermalCap") as? Bool ?? true {
            switch ProcessInfo.processInfo.thermalState {
            case .serious: m2_fps_cap(40)
            case .critical: m2_fps_cap(30)
            default: m2_fps_cap(0)
            }
        } else {
            m2_fps_cap(0)
        }
        // The game's clock stops in the pause menu, the map and its other screens (m2_script.cpp, bit 32): menu
        // controls while it stands, game controls again as soon as it runs.
        let paused = player && s & 32 != 0
        if paused != lastPaused {
            lastPaused = paused
            if player { gameMode = !paused; note("touch: game \(paused ? "paused" : "runs") -> \(paused ? "menu" : "game") controls") }
        }
        // Pause tapped but the game did not pause (or only for a moment the clock test missed): back to the game
        // controls instead of staying on the menu set while driving.
        if !gameMode && player && !paused && !mapOpen && !shopMenu && !lockpicking && !movie
            && pauseAskedAt != .distantPast && Date().timeIntervalSince(pauseAskedAt) > 3.0 {  // the pause bit needs 40+ frames
            pauseAskedAt = .distantPast
            gameMode = true
            note("touch: Pause tapped but the game runs -> game controls")
        }
        if paused || (gameMode && pauseAskedAt != .distantPast && Date().timeIntervalSince(pauseAskedAt) > 3.0) { pauseAskedAt = .distantPast }
        if let forced = ProcessInfo.processInfo.environment["M2_OVERLAY_CTX"] {  // test aid (simulator screenshots)
            gameMode = forced != "menu"; inCar = forced == "car"; movie = forced == "movie"
            weaponOpen = false; moreOpen = false; fighting = forced == "fight"; locked = forced == "scene"; lockedSince = locked ? .distantPast : nil
            if forced == "menu" { lastPlayer = true }
        }
        if context != before { situationChanged() }
        if !padConnected && padInUse() {
            padConnected = true
            releaseAll()
        }
        var stats = [CChar](repeating: 0, count: 512)
        if !editing, m2_stats_text(&stats, Int32(stats.count)) > 0 {
            // the phone's thermal state: a hot A18 lowers its clocks, which shows as falling fps
            let thermal = ["normal", "warm", "HOT", "CRITICAL"][min(3, ProcessInfo.processInfo.thermalState.rawValue)]
            let text = String(cString: stats) + "   thermal " + thermal
            if text != fpsLabel.text {
                fpsLabel.text = text
                placeLabel()
            }
            fpsLabel.isHidden = false
        }
        applyVisibility()
        CATransaction.flush()
    }

    private func situationChanged() {
        if mapDragging && !context.contains(.map) {  // the map closed under the finger: the left button would fire
            m2_touch_button(Int32(Mouse.left), 0)
            mapDragging = false
            pinchTouch = nil
            lookTouch = nil
        }
        if !context.contains(.menu) && !context.contains(.movie) { m2_input_to_game() }
        moreOpen = false
        weaponOpen = false
        for b in buttons where b.touch != nil && !visible(b) { release(b) }
        unlatch(where: { !self.visible($0) })
        if !(onFoot(context) || context == .car), stickTouch != nil { releaseStick() }
        if inCar && stickRun { setRun(stick: false, button: runButtonHeld) }
        if context.contains(.menu) { m2_cursor_unknown() }
        adoptOrphans()
    }

    // Fingers that stayed down while the controls changed under them (a pause blip, a short lock, getting in or out)
    // had lost their button or stick and did nothing until lifted: gas, steering or the stick went dead mid-drive.
    // Back in a game context they take up what is under them again: a held key (pedals, steering, handbrake: the
    // continuous ones, never a one-shot like F, E or M) or the stick, centred where the thumb is.
    private func adoptOrphans() {
        liveTouches = liveTouches.filter { !lost($0) }
        orphaned = orphaned.intersection(liveTouches)
        exitHeld = exitHeld.intersection(liveTouches)
        let c = context
        guard onFoot(c) || c == .car, !editing else { return }
        let continuous: Set<Int> = c == .car ? [SC.w, SC.a, SC.s, SC.d, SC.space] : []  // on foot Space jumps: never re-pressed
        for t in orphaned where !exitHeld.contains(t) && t !== stickTouch && t !== lookTouch && t !== pinchTouch
                && t !== dragTouch && !buttons.contains(where: { $0.touch === t }) {
            let p = t.location(in: self)
            if let b = buttons.first(where: { visible($0) && $0.touch == nil && $0.hit(p) }) {
                if case .key(let k) = b.action, continuous.contains(k), !b.isToggle {
                    orphaned.remove(t)
                    press(b, t)
                    note("touch: finger picked up again on \(b.caption)")
                }
            } else if (onFoot(c) || (c == .car && !carButtons)) && stickTouch == nil && p.x < bounds.width * 0.42
                        && p.y > bounds.height * 0.3 {
                orphaned.remove(t)
                stickTouch = t
                stickCenter = p
                updateStick(p)
                note("touch: finger picked up again as the stick")
            }
        }
    }

    private func hintEdit() {
        fpsLabel.text = "Правка: \(Self.editSets[editSet].1). Перетащи кнопку на новое место. «Набор» — следующий набор."
        fpsLabel.isHidden = false
        placeLabel()
    }

    private func unlatch(where cond: (Button) -> Bool) {
        for b in buttons where b.latched && cond(b) {
            b.latched = false
            if case .mouse(let m) = b.action { m2_touch_button(Int32(m), 0) } else { setRun(stick: stickRun, button: false) }
            paint(b)
        }
    }

    // ---- input to the host ----
    // The game reads the keyboard once a frame. A tap shorter than a frame (press and release in one pump of
    // events) would never be seen as down, so a key stays down for at least 0.12 s; a new press cancels a
    // release that is still waiting.
    private var keyDownAt: [Int: Date] = [:]
    private var heldKeys = Set<Int>(), everPressed = Set<Int>()
    private var keyCheckAt = Date.distantPast

    // The overlay's keys against SDL's key state, a few times a second. SDL lets go of every key when its window
    // loses focus (a notification banner, Control Center): the stick still pushed forward then did nothing until it
    // changed direction. The other way, a key SDL holds that the overlay let go of (a release that went missing) is
    // released: the player walked on by himself. A release still waiting out its 0.12 s is left alone.
    private func resyncKeys() {
        guard Date().timeIntervalSince(keyCheckAt) > 0.25 else { return }
        keyCheckAt = Date()
        for sc in heldKeys where m2_key_state(Int32(sc)) == 0 { m2_key(Int32(sc), 1) }
        for sc in everPressed where !heldKeys.contains(sc) && m2_key_state(Int32(sc)) != 0
                && Date().timeIntervalSince(keyDownAt[sc] ?? .distantPast) > 0.3 {
            m2_key(Int32(sc), 0)
        }
    }

    // A finger whose end never arrived (iOS can drop touchesEnded/Cancelled when views are re-ordered or a system
    // gesture takes over) kept its role: the stick held W (the player ran on alone) and, with the stick taken, the
    // next left thumb turned the camera instead. Gone touches are released here, every frame and on every new touch.
    private func lost(_ t: UITouch?) -> Bool {
        guard let t else { return false }
        return t.phase == .ended || t.phase == .cancelled || t.window == nil
    }
    private func reapLostTouches() {
        for b in buttons where lost(b.touch) { release(b) }
        if lost(stickTouch) { releaseStick() }
        if lost(pinchTouch) || (lost(lookTouch) && (mapDragging || pinchTouch != nil)) {
            if mapDragging { m2_touch_button(Int32(Mouse.left), 0); mapDragging = false }
            pinchTouch = nil
            lookTouch = nil
        }
        if lost(lookTouch) { lookTouch = nil }
        if lost(dragTouch) { dragButton = nil; dragStick = false; dragTouch = nil }
        liveTouches = liveTouches.filter { !lost($0) }
    }
    private var keyGen: [Int: Int] = [:]
    private func key(_ sc: Int, _ down: Bool) {
        keyGen[sc, default: 0] += 1
        if down { heldKeys.insert(sc); everPressed.insert(sc) } else { heldKeys.remove(sc) }
        if down {
            keyDownAt[sc] = Date()
            m2_key(Int32(sc), 1)
            return
        }
        let held = Date().timeIntervalSince(keyDownAt[sc] ?? .distantPast)
        if held >= 0.12 {
            m2_key(Int32(sc), 0)
        } else {
            let gen = keyGen[sc]
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.12 - held)) {
                if self.keyGen[sc] == gen { m2_key(Int32(sc), 0) }
            }
        }
    }
    private func tapKey(_ sc: Int) {
        key(sc, true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.key(sc, false) }
    }

    // The logos (NVIDIA, 2K...), the intro and other movies: Esc, as on the PC; a movie still playing after that
    // gets Enter too.
    private var lastSkip = Date.distantPast
    private func skipMovie() {
        guard Date().timeIntervalSince(lastSkip) > 0.3 else { return }
        lastSkip = Date()
        tapKey(SC.escape)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if m2_game_state() & 4 != 0 { self.tapKey(SC.enter) }
        }
    }

    private func press(_ b: Button, _ t: UITouch) {
        b.touch = t
        paint(b)
        haptic.impactOccurred()
        switch b.action {
        case .moreRow:
            moreOpen.toggle(); weaponOpen = false
        case .weaponRow:
            weaponOpen.toggle()
        case .skip:
            skipMovie()
        case .toGame:
            gameMode = true
            pauseAskedAt = .distantPast
        case .toMenu:
            pauseAskedAt = .distantPast
            releaseAll()
            b.touch = t
            gameMode = false
            situationChanged()
        case .wheel(let n):
            m2_wheel(Int32(n))
        case .sceneSkip:  // a scripted scene: Esc asks "skip?", Enter confirms
            tapKey(SC.escape)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.tapKey(SC.enter) }
        case .editStart:
            releaseAll()
            editing = true
            editSet = 0
            hintEdit()
        case .editSet:
            editSet = (editSet + 1) % Self.editSets.count
            hintEdit()
        case .editReset:
            for x in buttons { defaults.removeObject(forKey: x.saveKey) }
            defaults.removeObject(forKey: "pos|stick")
            setNeedsLayout()
        case .editDone:
            editing = false
            b.touch = nil
            paint(b)
            fpsLabel.text = nil
        case .pause:
            pauseAskedAt = Date()
            key(SC.escape, true)
        case .mouse(let m) where b.isToggle:  // aim: one tap on, one tap off
            b.latched.toggle()
            m2_touch_button(Int32(m), b.latched ? 1 : 0)
            paint(b)
        case .mouse(let m):
            m2_touch_button(Int32(m), 1)
        case .key where b.isToggle:  // run: one tap on, one tap off
            b.latched.toggle()
            setRun(stick: stickRun, button: b.latched)
            paint(b)
        case .key(let k):
            if b.ctx.contains(.weap) { weaponOpen = false; moreOpen = false }
            if k == SC.f && !stateKnown { manualCar.toggle() }  // the game cannot tell: guess
            if k == SC.f {  // in or out of a car: the stick lets go for a moment (the game cancels on movement)
                stickHoldUntil = Date().addingTimeInterval(inCar ? 1.0 : 2.0)
                if let st = stickTouch { updateStick(st.location(in: self)) }
                if inCar {
                    for b in buttons where b.ctx.contains(.carKeys) && b.touch != nil {
                        if let t = b.touch { exitHeld.insert(t) }
                        release(b)
                    }
                }
            }
            if k == SC.lshift && b.ctx.contains(.more) { setRun(stick: stickRun, button: true) } else { key(k, true) }
        }
        applyVisibility()
    }

    private func release(_ b: Button) {
        if let t = b.touch, !lost(t), !b.ctx.intersection([.foot, .fight, .car, .carKeys]).isEmpty,
           b.ctx.intersection([.menu, .map, .shop, .lockpick, .scene, .movie, .edit]).isEmpty {
            orphaned.insert(t)  // the finger stays down: adoptOrphans may give it its role back
        }
        b.touch = nil
        paint(b)
        switch b.action {
        case .moreRow, .weaponRow, .skip, .toGame, .toMenu, .wheel, .sceneSkip, .editStart, .editSet, .editReset, .editDone:
            break
        case .pause:  // the pause menu opens: menu controls
            key(SC.escape, false)
            releaseAll()
            gameMode = false
            situationChanged()
        case .mouse where b.isToggle, .key where b.isToggle:
            break
        case .mouse(let m):
            m2_touch_button(Int32(m), 0)
        case .key(let k):
            if k == SC.f && !stateKnown { inCar = manualCar }
            if k == SC.lshift && b.ctx.contains(.more) { setRun(stick: stickRun, button: false) } else { key(k, false) }
        }
        applyVisibility()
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeStick(knob: CGPoint(x: stickCenter.x + dx, y: stickCenter.y + dy))
        CATransaction.commit()
        let dead = stickR * 0.3
        // getting in or out of a car: a thumb resting on the stick cancelled the walk to the door (or drove off)
        let hold = Date() < stickHoldUntil
        let want = hold ? [false, false, false, false] : [dy < -dead, dx < -dead, dy > dead, dx > dead]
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
        if let t = stickTouch, !lost(t) { orphaned.insert(t) }
        stickTouch = nil
        updateStick(stickCenter)
        stickCenter = stickHome
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeStick(knob: stickHome)
        CATransaction.commit()
    }

    private func releaseAll() {
        for b in buttons where b.touch != nil { release(b) }
        if stickTouch != nil { releaseStick() }
        unlatch(where: { _ in true })
        setRun(stick: false, button: false)
        lookTouch = nil
        applyVisibility(force: true)
    }

    // ---- the map: drag, pinch, double tap ----
    private func mapTouchBegan(_ t: UITouch, _ p: CGPoint) {
        if lookTouch == nil {
            lookTouch = t
            lookLast = p
            lookStart = p
            lookStartTime = Date()
            lookMoved = false
            // the game drags its map with the left button held: press where the finger is
            m2_touch_cursor(Float(p.x), Float(p.y))
            m2_touch_button(Int32(Mouse.left), 1)
            mapDragging = true
        } else if pinchTouch == nil, let first = lookTouch {
            pinchTouch = t
            if mapDragging { m2_touch_button(Int32(Mouse.left), 0); mapDragging = false }
            let a = first.location(in: self)
            pinchDist = max(20, hypot(p.x - a.x, p.y - a.y))
        }
    }

    private func mapTouchMoved(_ t: UITouch, _ p: CGPoint) {
        if let pt = pinchTouch, let lt = lookTouch {
            let a = lt.location(in: self), b = pt.location(in: self)
            let d = hypot(a.x - b.x, a.y - b.y)
            let step: CGFloat = 1.16  // one wheel notch per 16 % of finger distance
            while d > pinchDist * step { m2_wheel(1); pinchDist *= step; haptic.impactOccurred(intensity: 0.4) }
            while d < pinchDist / step { m2_wheel(-1); pinchDist /= step; haptic.impactOccurred(intensity: 0.4) }
            return
        }
        guard t === lookTouch, mapDragging else { return }
        let dx = p.x - lookLast.x, dy = p.y - lookLast.y
        if !lookMoved && hypot(p.x - lookStart.x, p.y - lookStart.y) > 6 { lookMoved = true }
        // the engine accelerates the cursor: a little less than the finger keeps the map under it
        if lookMoved { m2_cursor_by(Float(dx * 0.6), Float(dy * 0.6)) }
        lookLast = p
    }

    private func mapTouchEnded(_ t: UITouch, cancelled: Bool = false) {
        if pinchTouch != nil {  // the end of a pinch ends the whole gesture
            pinchTouch = nil
            lookTouch = nil
            return
        }
        if mapDragging { m2_touch_button(Int32(Mouse.left), 0); mapDragging = false }
        let tap = !cancelled && !lookMoved && Date().timeIntervalSince(lookStartTime) < 0.35
        lookTouch = nil
        guard tap else { return }
        // a double tap: the marker at the cross (the first tap's click has moved the map there)
        if Date().timeIntervalSince(lastMapTap) < 0.4 {
            lastMapTap = .distantPast
            haptic.impactOccurred()
            m2_key(Int32(SC.enter), 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { m2_key(Int32(SC.enter), 0) }
        } else {
            lastMapTap = Date()
        }
    }

    // ---- touches ----
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if padConnected { padConnected = false; applyVisibility(force: true) }  // the touch controls are back
        let c = context
        if editing {  // drag a button; the editor's own buttons act
            for t in touches {
                let p = t.location(in: self)
                guard let b = buttons.last(where: { visible($0) && $0.hit(p) }) else {
                    if dragTouch == nil && !stickBase.isHidden && hypot(p.x - stickHome.x, p.y - stickHome.y) < stickR {
                        dragStick = true  // the movement stick moves too
                        dragTouch = t
                    }
                    continue
                }
                if b.ctx.contains(.edit) { press(b, t) } else if dragTouch == nil { dragButton = b; dragTouch = t }
            }
            applyVisibility(force: true)
            CATransaction.flush()
            return
        }
        reapLostTouches()
        liveTouches.formUnion(touches)
        for t in touches {
            let p = t.location(in: self)
            if let b = buttons.first(where: { visible($0) && $0.touch == nil && $0.hit(p) }) {
                press(b, t)
            } else if (onFoot(c) || (c == .car && !carButtons)) && stickTouch == nil && p.x < bounds.width * 0.42
                        && p.y > bounds.height * 0.3 {
                stickTouch = t
                stickCenter = p  // the stick appears under the thumb
                updateStick(p)
            } else if c.contains(.movie) {
                haptic.impactOccurred()
                skipMovie()  // anywhere on the screen during a movie
            } else if c.contains(.map) {
                mapTouchBegan(t, p)
            } else if lookTouch == nil {
                lookTouch = t
                lookLast = p
                lookStart = p
                lookStartTime = Date()
                lookMoved = false
            }
        }
        CATransaction.flush()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if editing {
                if t === dragTouch {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    if let b = dragButton {
                        b.center = p
                        b.layer.position = p
                    } else if dragStick {
                        stickHome = p
                        stickCenter = p
                        placeStick(knob: p)
                    }
                    CATransaction.commit()
                }
                continue
            }
            if context.contains(.map), t === lookTouch || t === pinchTouch {
                mapTouchMoved(t, p)
            } else if t === stickTouch {
                updateStick(p)
            } else if t === lookTouch {
                // from the touch's own previous point, clamped: a stale stored point made one huge step
                let q = t.previousLocation(in: self)
                let dx = max(-120, min(120, p.x - q.x)), dy = max(-120, min(120, p.y - q.y))
                if !lookMoved && hypot(p.x - lookStart.x, p.y - lookStart.y) > 8 { lookMoved = true }
                if context.contains(.menu) {
                    if lookMoved { m2_cursor_by(Float(dx), Float(dy)) }
                } else {
                    let g = 2.0 * camGain
                    m2_look(Float(dx * g), Float(dy * g * (invertY ? -1 : 1)))
                }
                lookLast = p
            }
        }
        CATransaction.flush()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        liveTouches.subtract(touches)
        orphaned.subtract(touches)
        exitHeld.subtract(touches)
        for t in touches {
            if t === dragTouch {
                if let b = dragButton {
                    defaults.set([Double(b.center.x / bounds.width), Double(b.center.y / bounds.height)], forKey: b.saveKey)
                } else if dragStick {
                    defaults.set([Double(stickHome.x / bounds.width), Double(stickHome.y / bounds.height)], forKey: "pos|stick")
                }
                dragButton = nil
                dragStick = false
                dragTouch = nil
                continue
            }
            if let b = buttons.first(where: { $0.touch === t }) {
                release(b)
            } else if t === pinchTouch || (t === lookTouch && (mapDragging || pinchTouch != nil)) {
                mapTouchEnded(t)
            } else if t === stickTouch {
                releaseStick()
            } else if t === lookTouch {
                // a tap in the menus: a click where the finger is
                if context.contains(.menu) && !lookMoved && Date().timeIntervalSince(lookStartTime) < 0.6 {
                    m2_touch_button(Int32(Mouse.left), 1)
                    m2_touch_button(Int32(Mouse.left), 0)
                }
                lookTouch = nil
            }
        }
        CATransaction.flush()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        liveTouches.subtract(touches)
        orphaned.subtract(touches)
        exitHeld.subtract(touches)
        for t in touches {
            if t === dragTouch { dragButton = nil; dragStick = false; dragTouch = nil }
            if let b = buttons.first(where: { $0.touch === t }) { release(b) }
            else if t === pinchTouch || (t === lookTouch && (mapDragging || pinchTouch != nil)) { mapTouchEnded(t, cancelled: true) }
            else if t === stickTouch { releaseStick() }
            else if t === lookTouch { lookTouch = nil }
        }
        CATransaction.flush()
    }
}

/// The game's pad rumble on the Taptic Engine, felt the way a console pad feels: one long continuous event whose
/// intensity and sharpness follow the host's two motors every tick (dynamic parameters, no new player per event),
/// plus a transient for each hit. Every Core Haptics call runs on `q`, never on the main thread the game runs on; the
/// engine is started once, asynchronously, and again after a reset or stop. 1.2.11-1.2.12 started the engine and
/// made a player for every event on the main thread.
final class Rumble {
    static let shared = Rumble()
    private let q = DispatchQueue(label: "mafia2.rumble", qos: .userInteractive)
    private var engine: CHHapticEngine?
    private var hum: CHHapticAdvancedPatternPlayer?
    private var humOn = false
    private var running = false, starting = false, dead = false, suspended = false
    private var failures = 0
    private var nextStart: CFTimeInterval = 0       // a failed start waits before the next try (backoff)
    private var lastApply: CFTimeInterval = 0       // the hum falls silent when the ticks stop (the game stalled)
    private var idleSince: CFTimeInterval = 0       // the engine stops after 10 s with nothing to play
    private var lastLevel: Float = -1, lastSharp: Float = -1
    private var quietSince: CFTimeInterval = 0
    private var pendingTest: Float = 0
    private var pendingTap: Float = 0, pendingTapSharp: Float = 0  // a hit that came while the engine was starting
    private let fallback = UIImpactFeedbackGenerator(style: .heavy)  // main thread only

    private init() {
        dead = !CHHapticEngine.capabilitiesForHardware().supportsHaptics
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.setSuspended(true) }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in self?.setSuspended(false) }
    }

    /// Every overlay tick: the motors right now (0...1) and the strongest hit since the last tick (0: none).
    func update(low: Float, high: Float, tap: Float, tapSharpness: Float, gain: Float) {
        q.async { self.apply(low: low, high: high, tap: tap, tapSharpness: tapSharpness, gain: gain) }
    }

    /// The launcher's test: a short crash-like rumble.
    func test(_ k: Float) {
        q.async { self.pendingTest = max(0.05, k); self.ensureEngine(); self.playPending() }
    }

    // ---- on q ----
    private func apply(low: Float, high: Float, tap: Float, tapSharpness: Float, gain: Float) {
        lastApply = CACurrentMediaTime()
        // the heavy motor feels deep (low sharpness), the light one like a fine buzz; the curve keeps the road subtle
        // (k 0.1-0.3: about 0.15-0.25) and crashes strong (k 1: 1)
        let k = max(low, high * 0.8)
        let level: Float = k < 0.03 || gain <= 0 ? 0 : min(1, (0.12 + 0.88 * powf(k, 1.5)) * gain)
        let sharp: Float = low + high > 0.001 ? 0.08 + 0.5 * high / (low + high) : 0.3
        if dead {
            if tap > 0.3 && gain > 0 { DispatchQueue.main.async { self.fallback.impactOccurred(intensity: CGFloat(tap)) } }
            return
        }
        if tap > 0.02 && gain > 0 && tap > pendingTap { pendingTap = min(1, tap * gain); pendingTapSharp = tapSharpness }
        if gain <= 0 { pendingTap = 0 }
        if level > 0 || pendingTap > 0 { ensureEngine() }
        guard running, let e = engine else { return }  // a pending hit plays once the engine runs (playPending)
        do {
            if level > 0 {
                quietSince = 0
                if hum == nil { hum = try makeHum(e) }
                let params = [CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: level, relativeTime: 0),
                              CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharp, relativeTime: 0)]
                if !humOn {
                    try? hum?.sendParameters(params, atTime: CHHapticTimeImmediate)
                    try hum?.start(atTime: CHHapticTimeImmediate)
                    humOn = true
                    lastLevel = -1
                }
                if abs(level - lastLevel) > 0.01 || abs(sharp - lastSharp) > 0.02 {
                    try hum?.sendParameters(params, atTime: CHHapticTimeImmediate)
                    lastLevel = level
                    lastSharp = sharp
                }
                // no tick for 250 ms (the game thread stalled: a load, a hitch): silent instead of holding a crash's level
                q.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self, self.humOn, CACurrentMediaTime() - self.lastApply > 0.22, self.lastLevel > 0 else { return }
                    try? self.hum?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: 0, relativeTime: 0)],
                                                  atTime: CHHapticTimeImmediate)
                    self.lastLevel = 0
                }
            } else if humOn {
                if lastLevel != 0 {
                    try hum?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: 0, relativeTime: 0)],
                                            atTime: CHHapticTimeImmediate)
                    lastLevel = 0
                }
                let t = CACurrentMediaTime()  // silent for a moment (no start / stop clicks), then stopped to save power
                if quietSince == 0 { quietSince = t } else if t - quietSince > 1.5 {
                    try hum?.stop(atTime: CHHapticTimeImmediate)
                    humOn = false
                    quietSince = 0
                }
            }
        } catch {
            hum = nil
            humOn = false
            lastLevel = -1
        }
        playPending()
        // nothing to play for 10 s (menus, vibration off, a pad): the engine stops; the next level or hit starts it
        let now = CACurrentMediaTime()
        if level > 0 || humOn || pendingTap > 0 || pendingTest > 0 { idleSince = 0 }
        else if idleSince == 0 { idleSince = now }
        else if now - idleSince > 10, running {
            engine?.stop(completionHandler: nil)
            lost()
            idleSince = 0
        }
    }

    private func makeHum(_ e: CHHapticEngine) throws -> CHHapticAdvancedPatternPlayer {
        // full intensity and no sharpness here: the dynamic parameters scale and shift them every tick
        let ev = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0)], relativeTime: 0, duration: 30)
        let p = try e.makeAdvancedPlayer(with: CHHapticPattern(events: [ev], parameters: []))
        p.loopEnabled = true
        return p
    }

    private func ensureEngine() {
        guard !dead, !suspended, !running, !starting, CACurrentMediaTime() >= nextStart else { return }
        if engine == nil {
            do {
                let e = try CHHapticEngine()
                e.playsHapticsOnly = true
                e.isAutoShutdownEnabled = false  // the hum is stopped when quiet; no cold start before every hit
                e.stoppedHandler = { [weak self] _ in self?.q.async { self?.lost() } }
                e.resetHandler = { [weak self] in self?.q.async { self?.lost() } }  // players are invalid after a reset
                engine = e
            } catch {
                dead = true
                return
            }
        }
        starting = true
        engine?.start { [weak self] error in
            guard let self else { return }
            self.q.async {
                self.starting = false
                if let error {  // a call, Siri, a server reset: try again later, never give up for the session
                    self.failures += 1
                    self.nextStart = CACurrentMediaTime() + min(8, 0.5 * pow(2, Double(self.failures)))
                    NSLog("rumble: haptic engine start failed (\(self.failures)): \(error)")
                } else if self.suspended {
                    self.engine?.stop(completionHandler: nil)
                } else {
                    self.failures = 0
                    self.running = true
                    self.playPending()
                }
            }
        }
    }

    private func lost() {
        running = false
        starting = false
        hum = nil
        humOn = false
        lastLevel = -1
    }

    private func setSuspended(_ on: Bool) {
        q.async {
            self.suspended = on
            guard on else { self.failures = 0; self.nextStart = 0; return }
            try? self.hum?.stop(atTime: CHHapticTimeImmediate)
            self.engine?.stop(completionHandler: nil)
            self.lost()
            self.pendingTap = 0
        }
    }

    // the launcher's test and a hit held back while the engine started
    private func playPending() {
        guard running, let e = engine else { return }
        if pendingTest > 0 {
            let k = pendingTest
            pendingTest = 0
            let d = 0.35
            let events = [
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: k),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35)], relativeTime: 0),
                CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: k),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.12)], relativeTime: 0, duration: d)]
            let fade = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 1), .init(relativeTime: d * 0.5, value: 0.7), .init(relativeTime: d, value: 0)], relativeTime: 0)
            try? e.makePlayer(with: CHHapticPattern(events: events, parameterCurves: [fade])).start(atTime: CHHapticTimeImmediate)
        }
        if pendingTap > 0.02 {
            let ev = CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, 0.3 + 0.7 * pendingTap)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: pendingTapSharp)], relativeTime: 0)
            pendingTap = 0
            try? e.makePlayer(with: CHHapticPattern(events: [ev], parameters: [])).start(atTime: CHHapticTimeImmediate)
        }
    }
}
