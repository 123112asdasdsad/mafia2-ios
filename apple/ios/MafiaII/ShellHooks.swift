// Hooks the native host calls into the Swift shell (src/native/apple_bridge.cpp declares them weak).
import UIKit

/// The port's credit, handed to the host the way the Android build's SetupActivity does (main.cpp checks it).
private let credit = strdup("Mafia II Android port by VinTeRuS")

@_cdecl("m2_ios_shell_credit")
public func m2IosShellCredit() -> UnsafePointer<CChar>? {
    UnsafePointer(credit)
}

/// The SDL window exists (main.cpp, after SDL_CreateWindow): put the touch controls over SDL's view.
@_cdecl("m2_ios_window_created")
public func m2IosWindowCreated(_ window: UnsafeMutableRawPointer?, _ view: UnsafeMutableRawPointer?) {
    guard let window else { return }
    let uiWindow = Unmanaged<UIWindow>.fromOpaque(window).takeUnretainedValue()
    // On the window itself, not on SDL's view: SDL_Metal_CreateView (the Vulkan surface, made later by DXVK) swaps the
    // view controller's view for its Metal view and drops the old view with everything on it. TouchOverlay.tick keeps
    // the overlay above the controller's view, which SDL re-adds to the window on top.
    let overlay = TouchOverlay(frame: uiWindow.bounds)
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    uiWindow.addSubview(overlay)
    TouchOverlay.shared = overlay
    // Keep the screen awake while the game runs: a game has no touches for minutes during cutscenes.
    UIApplication.shared.isIdleTimerDisabled = true
}

/// A blocking message for the host (main.cpp StartupFailure): SDL's message box looks for a key window, which an app
/// on the scene lifecycle (iOS 27) does not have the way SDL expects, so nothing showed. Shown on the visible window's
/// controller; the run loop turns until the user taps OK.
@_cdecl("m2_ios_show_message")
public func m2IosShowMessage(_ title: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>) -> Int32 {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let window = scenes.flatMap({ $0.windows }).first(where: { !$0.isHidden }),
          var top = window.rootViewController else { return 0 }
    while let presented = top.presentedViewController { top = presented }
    var done = false
    let alert = UIAlertController(title: String(cString: title), message: String(cString: text), preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done = true })
    top.present(alert, animated: true)
    while !done { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
    return 1
}

/// The launcher, shown before every start (main.cpp calls it where the language used to be asked): language, a
/// graphics preset, resolution, frame limit and the touch controls' options. The choices are kept in UserDefaults
/// and handed to the host as MAFIA2RE_* environment variables (config.cpp reads those before mafia2re.ini), so they
/// apply to this start. Returns the language: 0 Russian (pc/sds_ru), 1 English (pc/sds_en).
final class LauncherController: UIViewController {
    var done = false
    private let d = UserDefaults.standard
    private let stack = UIStackView()
    private let hint = UILabel()
    private let resHint = UILabel()
    private var controls: [String: UIControl] = [:]
    private static let ink = UIColor(red: 0.93, green: 0.89, blue: 0.80, alpha: 1)

    private static let presetHints = [
        "Быстро: дальность прорисовки ниже, простые тени, меньше машин. Ровные 60 кадров.",
        "Баланс: средние тени и дальность прорисовки, больше машин и прохожих.",
        "Красиво: всё как на ПК на максимуме. В городе кадров будет меньше.",
    ]

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.05, alpha: 1)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let play = UIButton(type: .system)
        var cfg = UIButton.Configuration.filled()
        cfg.title = "ИГРАТЬ"
        cfg.baseBackgroundColor = UIColor(red: 0.72, green: 0.11, blue: 0.10, alpha: 1)
        cfg.baseForegroundColor = .white
        cfg.cornerStyle = .large
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 40, bottom: 14, trailing: 40)
        play.configuration = cfg
        play.titleLabel?.font = .systemFont(ofSize: 20, weight: .heavy)
        play.addAction(UIAction { [weak self] _ in self?.done = true }, for: .touchUpInside)
        play.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(play)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: play.topAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),
            play.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            play.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10),
        ])
        let title = UILabel()
        title.text = "MAFIA II"
        title.font = .systemFont(ofSize: 30, weight: .black)
        title.textColor = Self.ink
        stack.addArrangedSubview(title)

        header("Игра")
        segment("Язык", key: "gameLanguage", ["Русский", "English"], def: 0)
        header("Графика")
        segment("Пресет", key: "preset", ["Быстро", "Баланс", "Красиво"], def: 0)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = UIColor(white: 0.6, alpha: 1)
        hint.numberOfLines = 0
        stack.addArrangedSubview(hint)
        segment("Разрешение", key: "resolution", ["540p", "720p", "1080p"], def: 0)
        resHint.font = .systemFont(ofSize: 12)
        resHint.textColor = UIColor(white: 0.6, alpha: 1)
        resHint.numberOfLines = 0
        stack.addArrangedSubview(resHint)
        resolutionChanged()
        segment("Экран", key: "screenMode", ["Широкий кадр", "16:9 с полями", "Растянуть 16:9"], def: 0)
        segment("Кадры в секунду", key: "fpsLimit5", ["Авто", "30", "40", "60", "Без лимита"], def: 0)
        toggle("Быстрые тени (меньше нагрузка на видеокарту, края теней грубее)", key: "fastShadows", def: false)
        toggle("Пропускать заставки NVIDIA и 2K", key: "skipLogos", def: true)
        toggle("Ровный темп (60 / 40 / 30 по нагрузке и нагреву)", key: "fpsStable", def: true)
        toggle("Снижать кадры при нагреве телефона", key: "thermalCap", def: true)
        toggle("Убавлять трафик, ткань и дальность при нехватке кадров (почти не помогает)", key: "loadGovernor2", def: false)
        toggle("Счётчик кадров и статистика", key: "stats", def: true)
        header("Управление")
        segment("В машине", key: "carControl", ["Джойстик", "Кнопки"], def: 0)
        segment("Мини-карта", key: "radarCorner", ["Справа внизу", "Слева вверху"], def: 1)
        toggle("«Действие» и «Сесть» только когда доступны", key: "contextActions", def: true)
        toggle("Подписи под кнопками", key: "labels", def: true)
        slider("Размер кнопок", key: "btnScale", min: 0.8, max: 1.4, def: 1.0)
        slider("Чувствительность камеры", key: "camGain", min: 0.4, max: 2.5, def: 1.0)
        slider("Яркость кнопок", key: "opacity", min: 0.25, max: 1.0, def: 0.6)
        toggle("Инверсия камеры по вертикали", key: "invertY", def: false)
        toggle("Бег при отклонении стика до края", key: "autoRun", def: true)
        presetChanged()
    }

    private func header(_ text: String) {
        let l = UILabel()
        l.text = text.uppercased()
        l.font = .systemFont(ofSize: 12, weight: .bold)
        l.textColor = UIColor(red: 0.80, green: 0.25, blue: 0.22, alpha: 1)
        stack.addArrangedSubview(l)
        stack.setCustomSpacing(6, after: l)
    }

    private func row(_ text: String, _ control: UIView) {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: 15, weight: .medium)
        l.textColor = Self.ink
        l.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let r = UIStackView(arrangedSubviews: [l, control])
        r.axis = .horizontal
        r.spacing = 16
        r.alignment = .center
        stack.addArrangedSubview(r)
    }

    private func segment(_ text: String, key: String, _ items: [String], def: Int) {
        let c = UISegmentedControl(items: items)
        c.selectedSegmentIndex = min(items.count - 1, max(0, d.object(forKey: key) as? Int ?? def))
        c.overrideUserInterfaceStyle = .dark
        c.addAction(UIAction { [weak self] _ in
            self?.d.set(c.selectedSegmentIndex, forKey: key)
            if key == "preset" { self?.presetChanged() }
            if key == "resolution" { self?.resolutionChanged() }
        }, for: .valueChanged)
        c.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        controls[key] = c
        row(text, c)
    }

    private func toggle(_ text: String, key: String, def: Bool) {
        let c = UISwitch()
        c.isOn = d.object(forKey: key) as? Bool ?? def
        c.onTintColor = UIColor(red: 0.72, green: 0.11, blue: 0.10, alpha: 1)
        c.addAction(UIAction { [weak self] _ in self?.d.set(c.isOn, forKey: key) }, for: .valueChanged)
        let spacer = UIView()
        let h = UIStackView(arrangedSubviews: [spacer, c])
        controls[key] = c
        row(text, h)
    }

    private func slider(_ text: String, key: String, min: Float, max: Float, def: Float) {
        let c = UISlider()
        c.minimumValue = min
        c.maximumValue = max
        c.value = Float(d.object(forKey: key) as? Double ?? Double(def))
        c.minimumTrackTintColor = UIColor(red: 0.72, green: 0.11, blue: 0.10, alpha: 1)
        c.addAction(UIAction { [weak self] _ in self?.d.set(Double(c.value), forKey: key) }, for: .valueChanged)
        c.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        controls[key] = c
        row(text, c)
    }

    private func resolutionChanged() {
        let r = min(2, max(0, d.object(forKey: "resolution") as? Int ?? 0))
        resHint.text = ["540p: ровные 60 кадров в городе (замерено на iPhone 16 Pro Max). Картинка увеличивается до экрана с повышением резкости.",
                        "720p: чётче, нагрузка на видеокарту в 1,8 раза выше, телефон греется сильнее.",
                        "1080p: 60 кадров, пока телефон холодный; прогревшись, он держит 30–40. В режиме «Авто» темп сразу 40."][r]
    }

    private func presetChanged() {
        let p = min(2, max(0, d.object(forKey: "preset") as? Int ?? 0))
        hint.text = Self.presetHints[p]
    }

    /// The choices as host settings for this start.
    func apply() -> Int32 {
        let preset = min(2, max(0, d.object(forKey: "preset") as? Int ?? 0))
        setenv("MAFIA2RE_GAME_DETAIL", String(preset), 1)
        setenv("MAFIA2RE_LOD_SCALE_PCT", preset == 0 ? "70" : "0", 1)  // 0: the game's own scale for the preset
        let heights = ["540", "720", "1080"]
        setenv("MAFIA2RE_RENDER_HEIGHT", heights[min(2, max(0, d.object(forKey: "resolution") as? Int ?? 0))], 1)
        // the 16:9 frame stretched over the whole screen (user32.cpp PresentRect) instead of bars at the sides
        // 0: the whole screen with a wider field of view (wide_view: the game is Hor+ past 16:9, user32.cpp /
        // m2_script.cpp InstallWideView), 1: 16:9 with bars, 2: 16:9 stretched (screen_fill)
        let screen = min(2, max(0, d.object(forKey: "screenMode") as? Int ?? 0))
        setenv("MAFIA2RE_WIDE_VIEW", screen == 0 ? "1" : "0", 1)
        setenv("MAFIA2RE_SCREEN_FILL", screen == 2 ? "1" : "0", 1)
        // Auto: 60 up to 720p, 40 at 1080p (a rate the phone can keep once it is warm; 40 divides the 120 Hz
        // screen evenly, like 30 and 60)
        let res = min(2, max(0, d.object(forKey: "resolution") as? Int ?? 0))
        let limits = [res == 2 ? "40" : "60", "30", "40", "60", "0"]
        setenv("MAFIA2RE_FPS_LIMIT", limits[min(4, max(0, d.object(forKey: "fpsLimit5") as? Int ?? 0))], 1)
        if d.bool(forKey: "fastShadows") { setenv("DXVK_APPLE_SHADOW_FILTERED", "1", 1) }
        setenv("MAFIA2RE_LOAD_GOVERNOR", (d.object(forKey: "loadGovernor2") as? Bool ?? false) ? "1" : "0", 1)
        setenv("MAFIA2RE_SKIP_LOGOS", (d.object(forKey: "skipLogos") as? Bool ?? true) ? "1" : "0", 1)
        setenv("MAFIA2RE_FPS_STABLE", (d.object(forKey: "fpsStable") as? Bool ?? true) ? "1" : "0", 1)
        setenv("MAFIA2RE_RADAR_CORNER", (d.object(forKey: "radarCorner") as? Int ?? 1) == 1 ? "1" : "0", 1)
        setenv("MAFIA2RE_STATS", (d.object(forKey: "stats") as? Bool ?? true) ? "1" : "0", 1)
        return Int32(d.object(forKey: "gameLanguage") as? Int ?? 0)
    }
}

@_cdecl("m2_ios_choose_language")
public func m2IosChooseLanguage() -> Int32 {
    var scene: UIWindowScene?
    for _ in 0..<500 where scene == nil {
        scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if scene == nil { CFRunLoopRunInMode(.defaultMode, 0.01, true) }
    }
    guard let scene else { return -1 }
    let window = UIWindow(windowScene: scene)
    let launcher = LauncherController()
    window.rootViewController = launcher
    window.makeKeyAndVisible()
    while !launcher.done { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
    let lang = launcher.apply()
    window.isHidden = true
    return lang
}
