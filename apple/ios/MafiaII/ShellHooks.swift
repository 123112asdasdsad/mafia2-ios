// Hooks the native host calls into the Swift shell (src/native/apple_bridge.cpp declares them weak).
import UIKit
import SceneKit
import CoreMotion
import AVFoundation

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
///
/// Look: the game's own menus (pause, options). A dim, blurred city behind everything (LauncherCity, built in code:
/// no game art in the app), black ink strokes behind the titles, upper-case serif items with the chosen one in a
/// white box, and the options as the game's tables: a name on the left, ◄ value ► on the right, a line about the
/// chosen row at the bottom, НАЗАД / ПО УМОЛЧАНИЮ in the bottom bar. Every label follows the chosen language at once.
final class LauncherController: UIViewController {
    var done = false
    private let d = UserDefaults.standard
    private var leaving = false
    private var freeRide = false  // МОДЫ → Free Ride: this start goes straight into the cut free ride (mod)

    static let ink = UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 1)
    static let dim = UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 0.5)
    static let off = UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 0.32)  // the game's greyed rows
    static let gold = ink  // (kept for older callers)

    // ---- language ----
    private var en: Bool { (d.object(forKey: "gameLanguage") as? Int ?? 0) == 1 }
    private func t(_ ru: String, _ en: String) -> String { self.en ? en : ru }
    private var relabels: [() -> Void] = []
    private func bind(_ f: @escaping () -> Void) { relabels.append(f); f() }
    private func relabelAll() {
        UIView.transition(with: view, duration: 0.2, options: .transitionCrossDissolve) {
            self.relabels.forEach { $0() }
            self.view.layoutIfNeeded()
            self.placeBox(animated: false)
        }
    }

    // ---- fonts: serif capitals for menus and titles (the game's), a condensed sans for the tables ----
    static func serif(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .regular)
        return UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: size)
    }
    static func table(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight, width: .condensed)
    }

    // ---- views ----
    private let city = LauncherCity(frame: .zero)
    private let video = MenuVideoView()  // the game's own menu background, from the player's copy
    private var music: AVAudioPlayer?
    private let sideShade = CAGradientLayer()
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let veil = UIView()
    // main menu
    private let home = UIView()
    private let titleBanner = InkBanner(seed: 7, trail: true)
    private let titleLabel = UILabel()
    private let menuStack = UIStackView()
    private var items: [UIButton] = []
    private let box = UIView()  // the white box behind the chosen item
    private var selected = 0
    private let version = UILabel()
    private let newsFrame = RoughFrame()
    private let newsTab = InkBanner(seed: 11, trail: false)
    private let newsTabLabel = UILabel()
    private let newsBody = UILabel()
    private let newsTap = UIButton(type: .custom)
    // a section: the game's options screen
    private let section = UIView()
    private let frameView = RoughFrame()
    private let tabBanner = InkBanner(seed: 3, trail: false)
    private let tabLabel = UILabel()
    private var pages: [UIScrollView] = []
    private var shownPage = -1
    private let about = UIView()
    private let descLabel = UILabel()
    private let backButton = UIButton(type: .custom)
    private let defaultsButton = UIButton(type: .custom)
    private var rowsByPage: [[OptionRow]] = []
    private let tabBar = UIStackView()
    private var tabButtons: [UIButton] = []
    private var settingsTab = 0
    private var focusedRow: OptionRow?
    private let haptic = UISelectionFeedbackGenerator()
    private let playModButton = UIButton(type: .custom)  // МОДЫ: start the free ride

    private static let presetHints = [
        ("Быстро: дальность прорисовки ниже, простые тени, меньше машин. Ровные 60 кадров.",
         "Fast: shorter draw distance, simple shadows, fewer cars. A steady 60 fps."),
        ("Баланс: средние тени и дальность прорисовки, больше машин и прохожих.",
         "Balanced: medium shadows and draw distance, more cars and people."),
        ("Красиво: всё как на ПК на максимуме. В городе кадров будет меньше.",
         "Beautiful: everything as on a PC at maximum. Fewer frames in the city."),
    ]
    private static let resHints = [
        ("540p: ровные 60 кадров в городе. Картинка увеличивается до экрана с повышением резкости.",
         "540p: a steady 60 fps in the city. The picture is upscaled to the screen and sharpened."),
        ("720p: чётче, нагрузка на видеокарту в 1,8 раза выше, телефон греется сильнее.",
         "720p: sharper, 1.8× the GPU load, the phone gets warmer."),
        ("1080p: 60 кадров, пока телефон холодный; прогревшись, держит 30–40. В режиме «Авто» темп сразу 40.",
         "1080p: 60 fps while the phone is cool, 30–40 once warm. “Auto” starts at 40."),
    ]
    private enum Kind {
        case settings, news, about, mods
        var title: (String, String) {
            switch self {
            case .settings: return ("НАСТРОЙКИ", "SETTINGS"); case .news: return ("НОВОСТИ", "NEWS")
            case .about: return ("ОБ ИГРЕ", "ABOUT"); case .mods: return ("МОДЫ", "MODS")
            }
        }
    }
    private var shownKind: Kind?
    private static let tabNames = [("ИГРА", "GAME"), ("УПРАВЛЕНИЕ", "CONTROLS"), ("ГРАФИКА", "GRAPHICS")]

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        for v in [city, blur, veil] as [UIView] {
            v.frame = view.bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(v)
        }
        city.alpha = 0
        video.frame = view.bounds
        video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        video.alpha = 0
        view.insertSubview(video, aboveSubview: veil)
        // darker behind the menu on the left, as the game's title screen
        sideShade.colors = [UIColor(white: 0, alpha: 0.72).cgColor, UIColor(white: 0, alpha: 0.25).cgColor, UIColor(white: 0, alpha: 0.35).cgColor]
        sideShade.locations = [0, 0.45, 1]
        sideShade.startPoint = CGPoint(x: 0, y: 0.5)
        sideShade.endPoint = CGPoint(x: 1, y: 0.5)
        view.layer.insertSublayer(sideShade, above: video.layer)
        veil.backgroundColor = UIColor(white: 0, alpha: 0.22)
        blur.alpha = 0.82  // the city shows through as soft lights, as the game's blurred scene behind its menus
        buildHome()
        buildSection()
        section.alpha = 0
        section.isHidden = true
    }

    // ---- the main menu: as the game's pause menu ----
    private func buildHome() {
        home.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(home)
        titleBanner.translatesAutoresizingMaskIntoConstraints = false
        home.addSubview(titleBanner)
        titleLabel.attributedText = NSAttributedString(string: "MAFIA II", attributes: [.kern: 4, .font: Self.serif(34), .foregroundColor: Self.ink])
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        home.addSubview(titleLabel)

        box.backgroundColor = Self.ink
        home.addSubview(box)
        menuStack.axis = .vertical
        menuStack.alignment = .leading
        menuStack.spacing = 4
        menuStack.translatesAutoresizingMaskIntoConstraints = false
        home.addSubview(menuStack)
        let names = [("ИГРАТЬ", "PLAY"), ("МОДЫ", "MODS"), ("НАСТРОЙКИ", "SETTINGS"), ("НОВОСТИ", "NEWS"), ("ОБ ИГРЕ", "ABOUT")]
        for (i, n) in names.enumerated() {
            let b = UIButton(type: .custom)
            b.titleLabel?.font = Self.serif(i == 0 ? 27 : 23)
            b.contentHorizontalAlignment = .left
            b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 14, bottom: 4, right: 18)
            bind { [unowned self, unowned b] in
                b.setTitle(t(n.0, n.1), for: .normal)
                b.sizeToFit()
            }
            b.addAction(UIAction { [weak self] _ in self?.tapItem(i) }, for: .touchUpInside)
            b.addAction(UIAction { [weak self] _ in self?.select(i, animated: true) }, for: .touchDown)
            items.append(b)
            menuStack.addArrangedSubview(b)
        }

        // the news on the right: what the latest update brought (all of them under НОВОСТИ)
        for v in [newsFrame, newsTab, newsTabLabel, newsBody, newsTap] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            home.addSubview(v)
        }
        newsBody.numberOfLines = 0
        newsTap.addAction(UIAction { [weak self] _ in self?.select(3, animated: true); self?.tapItem(3) }, for: .touchUpInside)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        bind { [unowned self] in
            newsTabLabel.attributedText = NSAttributedString(string: t("НОВОЕ В \(v)", "NEW IN \(v)"), attributes: [.kern: 1.2, .font: Self.serif(19), .foregroundColor: Self.ink])
            let latest = Self.news.first!
            let body = NSMutableAttributedString()
            for line in (en ? latest.en : latest.ru) {
                body.append(NSAttributedString(string: "▪︎  " + line + "\n", attributes: [.font: Self.table(15), .foregroundColor: Self.ink,
                                                                                         .paragraphStyle: Self.listStyle]))
            }
            body.append(NSAttributedString(string: t("Все обновления — в разделе «Новости»", "Every update is under News"),
                                           attributes: [.font: Self.table(12), .foregroundColor: Self.dim]))
            newsBody.attributedText = body
        }

        version.font = Self.table(12, .medium)
        version.textColor = Self.dim
        version.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(version)
        bind { [unowned self] in version.text = t("iOS-порт: dedsec   •   версия \(v)", "iOS port: dedsec   •   version \(v)") }

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            home.leadingAnchor.constraint(equalTo: g.leadingAnchor), home.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            home.topAnchor.constraint(equalTo: g.topAnchor), home.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            titleBanner.leadingAnchor.constraint(equalTo: home.leadingAnchor, constant: 6),
            titleBanner.topAnchor.constraint(equalTo: home.topAnchor, constant: 22),
            titleBanner.widthAnchor.constraint(equalToConstant: 330), titleBanner.heightAnchor.constraint(equalToConstant: 56),
            titleLabel.leadingAnchor.constraint(equalTo: titleBanner.leadingAnchor, constant: 30),
            titleLabel.centerYAnchor.constraint(equalTo: titleBanner.centerYAnchor, constant: -1),
            menuStack.leadingAnchor.constraint(equalTo: home.leadingAnchor, constant: 22),
            menuStack.bottomAnchor.constraint(equalTo: home.bottomAnchor, constant: -34),
            newsFrame.trailingAnchor.constraint(equalTo: home.trailingAnchor, constant: -26),
            newsFrame.widthAnchor.constraint(equalTo: home.widthAnchor, multiplier: 0.40),
            newsFrame.topAnchor.constraint(equalTo: home.topAnchor, constant: 58),
            newsFrame.bottomAnchor.constraint(lessThanOrEqualTo: home.bottomAnchor, constant: -40),
            newsTab.leadingAnchor.constraint(equalTo: newsFrame.leadingAnchor, constant: -6),
            newsTab.bottomAnchor.constraint(equalTo: newsFrame.topAnchor, constant: 12),
            newsTab.heightAnchor.constraint(equalToConstant: 40),
            newsTab.widthAnchor.constraint(equalTo: newsTabLabel.widthAnchor, constant: 44),
            newsTabLabel.leadingAnchor.constraint(equalTo: newsTab.leadingAnchor, constant: 20),
            newsTabLabel.centerYAnchor.constraint(equalTo: newsTab.centerYAnchor),
            newsBody.leadingAnchor.constraint(equalTo: newsFrame.leadingAnchor, constant: 18),
            newsBody.trailingAnchor.constraint(equalTo: newsFrame.trailingAnchor, constant: -18),
            newsBody.topAnchor.constraint(equalTo: newsFrame.topAnchor, constant: 24),
            newsFrame.bottomAnchor.constraint(equalTo: newsBody.bottomAnchor, constant: 16),
            newsTap.leadingAnchor.constraint(equalTo: newsTab.leadingAnchor), newsTap.trailingAnchor.constraint(equalTo: newsFrame.trailingAnchor),
            newsTap.topAnchor.constraint(equalTo: newsTab.topAnchor), newsTap.bottomAnchor.constraint(equalTo: newsFrame.bottomAnchor),
            version.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -18),
            version.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
        ])
        paintItems()
    }

    private static let listStyle: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacing = 5
        p.headIndent = 18
        return p
    }()

    // The port's updates, newest first (shown on the main screen and under НОВОСТИ).
    static let news: [(v: String, ru: [String], en: [String])] = [
        ("1.2.16", ["Rags to Riches: вырезанная карьера в банде — 71 задание запускаются из меню модов (экспериментально)",
                    "Кнопка «Моды» в свободной езде: телепорт по 24 местам, 6 погод, Walker Rocket в гараж"],
                   ["Rags to Riches: the cut gang career, 71 jobs started from the mods menu (experimental)",
                    "A Mods button in the free ride: 24 places to jump to, 6 weathers, a Walker Rocket for the garage"]),
        ("1.2.15", ["Отдельное меню «Моды»: свободная езда, «начать заново» и что ещё нашлось в файлах игры", "5 новых костюмов из файлов игры: два для Вито и три для Джо", "Звуки и вибрация в лаунчере (отключаются в настройках)"],
                   ["A separate Mods menu: Free Ride, Start over, and what else was found in the game files", "5 more outfits from the game files: two for Vito, three for Joe", "Sounds and vibration in the launcher (can be switched off in the settings)"]),
        ("1.2.14", ["Кнопка «Свободная езда» в лаунчере: сразу в вырезанный режим, без меню игры", "Свободная езда хранит свои сохранения отдельно: сюжет не затирается"],
                   ["A Free Ride button in the launcher: straight into the cut mode, no game menus", "Free Ride keeps its own saves: the story is never overwritten"]),
        ("1.2.13", ["Управление больше не зависает в машине: палец на педали или руле подхватывается снова", "Ложная «пауза» во время езды исправлена", "Вибрация как у геймпада: два мотора, плавный гул дороги, сильные удары при авариях"],
                   ["Controls no longer freeze in the car: a finger left on a pedal or the wheel is picked up again", "No more false 'pause' while driving", "Gamepad-like vibration: two motors, a smooth road hum, hard hits on crashes"]),
        ("1.2.12", ["Вибрация в машине, как задумано в игре для руля: аварии, удары, тряска на дороге и заносы", "Попадания по герою вибрируют сильнее", "Мод «Вырезанный контент»: свободная езда и 12 костюмов (по умолчанию выключен)"],
                   ["In-car vibration, the game's own steering-wheel feedback: crashes, impacts, road and skids", "Hits on the player rumble harder", "Cut Content mod: Free Ride and 12 outfits (off by default)"]),
        ("1.2.11", ["Вибрация как у геймпада: плотная отдача через Core Haptics вместо короткого щелчка", "Проверка вибрации: включите её в «Управлении»"],
                   ["Gamepad-like vibration: a full rumble through Core Haptics instead of a short tap", "Vibration test: switch it on under Controls"]),
        ("1.2.10", ["Вибрация при авариях: чем сильнее удар, тем сильнее отдача", "Чище звук: плавный пересчёт частоты 44,1 → 48 кГц и мягкий ограничитель вместо обрезки", "«Новости» и «Об игре» панелями"],
                   ["Vibration on crashes: the harder the hit, the stronger it is", "Cleaner sound: smooth 44.1 → 48 kHz resampling and a soft limiter instead of clipping", "News and About as panels"]),
        ("1.2.9", ["Новая иконка и своё имя приложения: com.dedsec.mafia2", "Игра, сохранения и настройки сами переезжают из прежнего приложения"],
                  ["A new icon and the app's own identifier: com.dedsec.mafia2", "The game, saves and settings move over from the previous app by themselves"]),
        ("1.2.8", ["Вибрация как у геймпада: выстрелы, удары, аварии", "Новый лаунчер в стиле меню игры: фон и музыка из вашей копии", "Новости и настройки с вкладками"],
                  ["Gamepad-style vibration: shots, hits, crashes", "A new launcher in the game's menu style: background and music from your copy", "News, and settings in tabs"]),
        ("1.2.7", ["Спидометр стоит справа от мини-карты"], ["The speedometer sits right of the minimap"]),
        ("1.2.6", ["Персонаж больше не бежит сам и камера не улетает: потерянные касания и клавиши восстанавливаются",
                   "Статистика больше не закрывает мини-карту", "Стик отпускается при посадке в машину"],
                  ["No more running on alone or a flying camera: lost touches and keys recover", "The stats no longer cover the minimap", "The stick lets go while getting into a car"]),
        ("1.2.5", ["Карта: перетаскивание, щипок для масштаба, двойной тап ставит метку", "Кнопки из таблицы клавиш самой игры: «Разбить», «Убрать оружие», «Шаг»"],
                  ["Map: drag, pinch to zoom, double tap sets a marker", "Buttons from the game's own key table: Break, Holster, Walk"]),
        ("1.2.3", ["Кнопки взлома замков машин", "Мини-карта слева вверху"], ["Lockpick buttons for car locks", "The minimap at the top left"]),
        ("1.2.2", ["Кнопки взлома дверных замков"], ["Lockpick buttons for door locks"]),
        ("1.2.1", ["Тени быстрее: в городе на четверть меньше нагрузки"], ["Faster shadows: a quarter less load in the city"]),
    ]

    private func paintItems() {
        for (k, b) in items.enumerated() {
            b.setTitleColor(k == selected ? .black : Self.ink, for: .normal)
            b.setTitleColor(k == selected ? .black : .white, for: .highlighted)
        }
    }

    private func placeBox(animated: Bool) {
        guard selected < items.count else { return }
        home.layoutIfNeeded()
        let b = items[selected]
        let f = b.convert(b.bounds, to: home).insetBy(dx: -2, dy: 1)
        if animated {
            UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.box.frame = f
            }
        } else {
            box.frame = f
        }
    }

    private func select(_ i: Int, animated: Bool) {
        guard i != selected else { return }
        selected = i
        cue(.move)
        paintItems()
        placeBox(animated: animated)
    }

    private func tapItem(_ i: Int) {
        select(i, animated: true)
        switch i {
        case 0: start()
        case 1: openSection(.mods)
        case 2: openSection(.settings)
        case 3: openSection(.news)
        default: openSection(.about)
        }
    }


    // ---- a section: the game's options screen ----
    private func buildSection() {
        section.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(section)
        frameView.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(frameView)
        tabBanner.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(tabBanner)
        tabLabel.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(tabLabel)
        descLabel.font = Self.table(13)
        descLabel.textColor = Self.dim
        descLabel.numberOfLines = 2
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(descLabel)
        for (b, name, act) in [(backButton, ("НАЗАД", "BACK"), #selector(back)), (defaultsButton, ("ПО УМОЛЧАНИЮ", "DEFAULTS"), #selector(resetPage))] {
            b.titleLabel?.font = Self.serif(15)
            b.setTitleColor(Self.ink, for: .normal)
            b.setTitleColor(.white, for: .highlighted)
            b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 10)
            b.translatesAutoresizingMaskIntoConstraints = false
            bind { [unowned self, unowned b] in b.setTitle("▪︎  " + t(name.0, name.1), for: .normal) }
            b.addTarget(self, action: act, for: .touchUpInside)
            section.addSubview(b)
        }
        playModButton.titleLabel?.font = Self.serif(16)
        playModButton.setTitleColor(.black, for: .normal)
        playModButton.setTitleColor(UIColor(white: 0.3, alpha: 1), for: .highlighted)
        playModButton.backgroundColor = Self.ink
        playModButton.contentEdgeInsets = UIEdgeInsets(top: 7, left: 14, bottom: 7, right: 16)
        playModButton.translatesAutoresizingMaskIntoConstraints = false
        bind { [unowned self] in playModButton.setTitle(t("ЗАПУСТИТЬ СВОБОДНУЮ ЕЗДУ", "START FREE RIDE"), for: .normal) }
        playModButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.freeRide = true
            self.start()
        }, for: .touchUpInside)
        section.addSubview(playModButton)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            playModButton.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: 6),
            playModButton.topAnchor.constraint(equalTo: frameView.bottomAnchor, constant: 6),
            section.leadingAnchor.constraint(equalTo: g.leadingAnchor), section.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            section.topAnchor.constraint(equalTo: g.topAnchor), section.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            frameView.leadingAnchor.constraint(equalTo: section.leadingAnchor, constant: 28),
            frameView.trailingAnchor.constraint(equalTo: section.trailingAnchor, constant: -28),
            frameView.topAnchor.constraint(equalTo: section.topAnchor, constant: 44),
            frameView.bottomAnchor.constraint(equalTo: section.bottomAnchor, constant: -44),
            tabBanner.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: -6),
            tabBanner.bottomAnchor.constraint(equalTo: frameView.topAnchor, constant: 14),
            tabBanner.heightAnchor.constraint(equalToConstant: 46),
            tabBanner.widthAnchor.constraint(equalTo: tabLabel.widthAnchor, constant: 48),
            tabLabel.leadingAnchor.constraint(equalTo: tabBanner.leadingAnchor, constant: 22),
            tabLabel.centerYAnchor.constraint(equalTo: tabBanner.centerYAnchor),
            descLabel.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: 20),
            descLabel.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: -20),
            descLabel.bottomAnchor.constraint(equalTo: frameView.bottomAnchor, constant: -10),
            backButton.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: -6),
            backButton.topAnchor.constraint(equalTo: frameView.bottomAnchor, constant: 4),
            defaultsButton.centerXAnchor.constraint(equalTo: section.centerXAnchor),
            defaultsButton.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
        ])
        bind { [unowned self] in
            if let k = shownKind { setTab(k.title) }
        }

        // the settings' tabs, as the game's ◄ ПЕШКОМ | ЗА РУЛЕМ ► bar
        tabBar.distribution = .fillEqually
        tabBar.spacing = 0
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(tabBar)
        for (i, n) in Self.tabNames.enumerated() {
            let b = UIButton(type: .custom)
            b.titleLabel?.font = Self.serif(17)
            bind { [unowned self, unowned b] in b.setTitle(t(n.0, n.1), for: .normal) }
            b.addAction(UIAction { [weak self] _ in self?.showTab(i) }, for: .touchUpInside)
            tabButtons.append(b)
            tabBar.addArrangedSubview(b)
        }
        NSLayoutConstraint.activate([
            tabBar.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: 14),
            tabBar.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: -14),
            tabBar.topAnchor.constraint(equalTo: frameView.topAnchor, constant: 16),
            tabBar.heightAnchor.constraint(equalToConstant: 32),
        ])

        // settings: screen, frames, language, start
        let set = page()
        choice(set, ("Язык игры", "Game language"), key: "gameLanguage", [("Русский", "Русский"), ("English", "English")], def: 0,
               sub: ("Язык текста и озвучки игры", "The game's text and voice language")) { [weak self] in self?.relabelAll() }
        choice(set, ("Кадр", "Frame"), key: "screenMode", [("Широкий", "Wide"), ("16:9 с полями", "16:9 bars"), ("Растянуть", "Stretch")], def: 0,
               sub: ("Широкий: весь экран с более широким обзором", "Wide: the whole screen with a wider view"))
        choice(set, ("Кадры в секунду", "Frame rate"), key: "fpsLimit5", [("Авто", "Auto"), ("30", "30"), ("40", "40"), ("60", "60"), ("∞", "∞")], def: 0,
               sub: ("Авто: 60, а при 1080p сразу 40", "Auto: 60, and 40 right away at 1080p"))
        toggle(set, ("Ровный темп", "Steady pace"), sub: ("60 / 40 / 30 по нагрузке и нагреву", "60 / 40 / 30 by load and heat"), key: "fpsStable", def: true)
        toggle(set, ("Снижать кадры при нагреве", "Lower the rate when hot"), sub: ("Телефон дольше остаётся холодным", "Keeps the phone cooler for longer"), key: "thermalCap", def: true)
        toggle(set, ("Счётчик кадров", "Frame counter"), sub: ("FPS, нагрузка и температура вверху экрана", "FPS, load and heat at the top of the screen"), key: "stats", def: true)
        toggle(set, ("Пропускать заставки", "Skip intro logos"), sub: ("Логотипы NVIDIA и 2K при старте", "NVIDIA and 2K logos at start"), key: "skipLogos", def: true)
        toggle(set, ("Музыка в меню", "Menu music"), sub: ("Тема главного меню из вашей копии игры", "The title theme from your copy of the game"), key: "launcherMusic", def: true) { [weak self] on in
            self?.setMusic(on)
        }
        toggle(set, ("Звуки меню", "Menu sounds"), sub: ("Щелчки и отклик лаунчера", "The launcher's clicks and cues"), key: "launcherSounds", def: true) { on in
            if on { LauncherSound.shared.play(.confirm) }
        }

        let ctl = page()
        choice(ctl, ("В машине", "In the car"), key: "carControl", [("Джойстик", "Stick"), ("Кнопки", "Buttons")], def: 0,
               sub: ("Руль стиком или кнопками влево / вправо и педалями", "Steer with the stick or with left / right buttons and pedals"))
        choice(ctl, ("Мини-карта", "Minimap"), key: "radarCorner", [("Справа внизу", "Bottom right"), ("Слева вверху", "Top left")], def: 1,
               sub: ("Слева вверху спидометр встаёт справа от карты", "At the top left the speedometer sits right of the map"))
        toggle(ctl, ("Вибрация", "Vibration"), sub: ("Выстрелы и аварии, как у геймпада, и отклик лаунчера. Включите — телефон вздрогнет для проверки",
                                                      "Shots and crashes, as on a gamepad, and the launcher's feedback. Switch on to feel a test buzz"),
               key: "vibration", def: true) { on in if on { TouchOverlay.rumble(strength: 0.9) } }
        toggle(ctl, ("Контекстные кнопки", "Context buttons"), sub: ("«Действие» и «Сесть» только когда доступны", "“Action” and “Enter” only when available"), key: "contextActions", def: true)
        toggle(ctl, ("Подписи под кнопками", "Button labels"), sub: ("Название под каждой кнопкой", "A name under every button"), key: "labels", def: true)
        slider(ctl, ("Размер кнопок", "Button size"), key: "btnScale", min: 0.8, max: 1.4, step: 0.1, def: 1.0, format: "×%.1f")
        slider(ctl, ("Чувствительность камеры", "Camera sensitivity"), key: "camGain", min: 0.4, max: 2.5, step: 0.1, def: 1.0, format: "×%.1f")
        slider(ctl, ("Яркость кнопок", "Button opacity"), key: "opacity", min: 0.25, max: 1.0, step: 0.05, def: 0.6, format: "%.0f%%", scale: 100)
        toggle(ctl, ("Инверсия камеры", "Invert camera"), sub: ("По вертикали", "Vertical"), key: "invertY", def: false)
        toggle(ctl, ("Бег у края стика", "Run at the stick's edge"), sub: ("Отклоните стик до упора, чтобы бежать", "Push the stick all the way to run"), key: "autoRun", def: true)

        let gfx = page()
        choice(gfx, ("Пресет", "Preset"), key: "preset", [("Быстро", "Fast"), ("Баланс", "Balanced"), ("Красиво", "Beautiful")], def: 0,
               subFn: { [unowned self] in let p = min(2, max(0, d.object(forKey: "preset") as? Int ?? 0)); return t(Self.presetHints[p].0, Self.presetHints[p].1) })
        choice(gfx, ("Разрешение", "Resolution"), key: "resolution", [("540p", "540p"), ("720p", "720p"), ("1080p", "1080p")], def: 0,
               subFn: { [unowned self] in let r = min(2, max(0, d.object(forKey: "resolution") as? Int ?? 0)); return t(Self.resHints[r].0, Self.resHints[r].1) })
        choice(gfx, ("Текстуры", "Textures"), key: "textureSave", [("Экономия памяти", "Save memory"), ("Полные", "Full")], def: 0,
               sub: ("Экономия: текстуры от 1024 пикселей на уровень меньше. При 540p и 720p разницы почти не видно, а памяти уходит заметно меньше",
                     "Save: textures of 1024 pixels and up one level smaller. At 540p and 720p it hardly shows, and it takes much less memory"))
        toggle(gfx, ("Быстрые тени", "Fast shadows"), sub: ("Меньше нагрузка на видеокарту, края теней грубее", "Less GPU load, rougher shadow edges"), key: "fastShadows", def: false)

        // news: a panel per update, two to a row
        let nw = page()
        stackOf(nw).spacing = 12
        var row: UIStackView?
        for (k, n) in Self.news.enumerated() {
            let card = PanelCard()
            bind { [unowned self, unowned card] in
                card.set(title: t("ВЕРСИЯ ", "VERSION ") + n.v, tag: k == 0 ? t("НОВОЕ", "NEW") : nil, lines: en ? n.en : n.ru)
            }
            if k % 2 == 0 { row = Self.cardRow(); stackOf(nw).addArrangedSubview(row!) }
            row?.addArrangedSubview(card)
        }
        if Self.news.count % 2 == 1 { row?.addArrangedSubview(UIView()) }

        // about: four panels
        let ab = page()
        stackOf(ab).spacing = 12
        let game = PanelCard(), port = PanelCard(), system = PanelCard(), base = PanelCard()
        bind { [unowned self] in
            game.set(title: t("ОБ ИГРЕ", "THE GAME"), tag: nil, lines: [
                t("Mafia II на iPhone: оригинальный код игры перекомпилирован из вашей копии GOG", "Mafia II on the iPhone: the game's original code recompiled from your GOG copy"),
                t("Графика: DXVK → MoltenVK → Metal", "Graphics: DXVK → MoltenVK → Metal"),
                t("Нужна ваша копия игры, файлы игры в приложение не входят", "Your own copy of the game is needed, no game files come with the app")])
            port.set(title: t("iOS-ПОРТ: DEDSEC", "iOS PORT: DEDSEC"), tag: nil, lines: [
                t("Сенсорное управление и жесты карты", "Touch controls and map gestures"),
                t("Лаунчер, вибрация, мини-карта и спидометр", "Launcher, vibration, minimap and speedometer"),
                t("Оптимизация под iPhone: тени, текстуры, звук", "iPhone optimisation: shadows, textures, sound")])
            system.set(title: t("СИСТЕМА", "SYSTEM"), tag: nil, lines: systemLines())
            base.set(title: t("ОСНОВА", "BASED ON"), tag: nil, lines: ["mafia2-re — Mafia II Android port by VinTeRuS"])
        }
        let r1 = Self.cardRow(), r2 = Self.cardRow()
        r1.addArrangedSubview(game); r1.addArrangedSubview(port)
        r2.addArrangedSubview(system); r2.addArrangedSubview(base)
        stackOf(ab).addArrangedSubview(r1)
        stackOf(ab).addArrangedSubview(r2)

        // mods: what the cut-content mod brings back (src/native/m2_mod_cut.cpp, docs/cut-content.md) and its options
        let md = page()
        stackOf(md).spacing = 0
        let ride = PanelCard(), found = PanelCard()
        bind { [unowned self] in
            ride.set(title: t("СВОБОДНАЯ ЕЗДА", "FREE RIDE"), tag: t("МОД", "MOD"), lines: [
                t("Вырезанный режим из файлов игры: летний Эмпайр-Бей, все машины в гараже, свои сохранения",
                  "The cut mode from the game files: summer Empire Bay, every car in the garage, saves of its own"),
                t("В игре кнопка «Моды»: телепорт по 24 местам, 6 погод, Walker Rocket в гараж",
                  "In the game, the Mods button: 24 places to jump to, 6 weathers, a Walker Rocket for the garage"),
                t("Rags to Riches — вырезанная карьера в банде: 71 задание за итальянцев, китайцев, ирландцев, бомберов и угон машин (экспериментально)",
                  "Rags to Riches, the cut gang career: 71 jobs for the Italians, Chinese, Irish, Bombers and car thefts (experimental)")])
            found.set(title: t("НАЙДЕНО, НО НЕ ИГРАБЕЛЬНО", "FOUND, NOT PLAYABLE"), tag: nil, lines: [
                t("«Wheels on Fire» (побочка 9-й главы): цель появляется, но охраны и машин в файлах нет",
                  "Wheels on Fire (a chapter 9 side job): the objective comes up, but its guards and cars are not in the files"),
                t("Полугусеничный грузовик: в архиве не хватает данных, из гаража не выезжает", "A half-track: its archive is incomplete, it never leaves the garage"),
                t("Тестовая миссия разработчиков — автоматический стресс-тест, демо с Gamescom — без своих роликов",
                  "The developers' test mission is an automatic stress test; the Gamescom demo lacks its cutscenes")])
        }
        choice(md, ("Свободная езда", "Free Ride"), key: "freeRideFresh", [("Продолжить", "Continue"), ("Начать заново", "Start over")], def: 0,
               sub: ("Начать заново: сохранение свободной езды удаляется при запуске. Сюжет не трогается",
                     "Start over: the free ride's save is deleted at the start. The story is not touched"))
        choice(md, ("Костюм", "Outfit"), key: "modCutOutfit",
               [("Обычный", "Usual")] + Self.modCutOutfits.map { ($0.1, $0.2) }, def: 0,
               sub: ("Неиспользованные модели из файлов игры: Rags to Riches, Вито и Джо (у Джо лицо остаётся тёмным). Надевается после загрузки",
                     "Unused models from the game files: Rags to Riches, Vito and Joe (Joe's face stays dark). Put on after a load"))
        toggle(md, ("Костюм и в сюжете", "Outfit in the story too"),
               sub: ("Выбранный костюм надевается и по кнопке «Играть». Выкл: сюжет как в оригинале",
                     "The chosen outfit is put on under Play too. Off: the story as released"),
               key: "modCut", def: false)
        let modCards = Self.cardRow()
        modCards.addArrangedSubview(ride)
        modCards.addArrangedSubview(found)
        if let last = stackOf(md).arrangedSubviews.last { stackOf(md).setCustomSpacing(14, after: last) }
        stackOf(md).addArrangedSubview(modCards)
        rowsByPage = pages.map { p in stackOf(p).arrangedSubviews.compactMap { $0 as? OptionRow } }
        for p in pages { p.isHidden = true }
    }

    private static func cardRow() -> UIStackView {
        let r = UIStackView()
        r.axis = .horizontal
        r.distribution = .fillEqually
        r.alignment = .fill
        r.spacing = 12
        return r
    }

    // the phone and the game files, for the SYSTEM panel
    private func systemLines() -> [String] {
        var u = utsname()
        uname(&u)
        let model = withUnsafeBytes(of: &u.machine) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let hasGame = FileManager.default.fileExists(atPath: docs.appendingPathComponent("game/pc/mafia2.exe").path)
        let free = (try? docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        let ram = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        return [
            "\(model) • iOS \(UIDevice.current.systemVersion) • \(t("версия", "version")) \(v)",
            String(format: t("Память %.0f ГБ, свободно на диске %.1f ГБ", "Memory %.0f GB, %.1f GB free on disk"), ram, Double(free) / 1_073_741_824),
            hasGame ? t("Файлы игры найдены", "Game files found") : t("Файлы игры не найдены", "Game files not found"),
        ]
    }

    private func setTab(_ n: (String, String)) {
        tabLabel.attributedText = NSAttributedString(string: t(n.0, n.1), attributes: [.kern: 1.5, .font: Self.serif(23), .foregroundColor: Self.ink])
    }

    // pages: 0..2 the settings' tabs, 3 news, 4 about, 5 mods
    private func showPage(_ i: Int) {
        shownPage = i
        for (k, p) in pages.enumerated() { p.isHidden = k != i; p.contentOffset = .zero }
        focus(i < rowsByPage.count ? rowsByPage[i].first : nil)
    }

    private func showTab(_ i: Int) {
        let from = settingsTab
        if i != from { cue(.change) }
        settingsTab = i
        UIView.transition(with: tabBar, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            for (k, b) in self.tabButtons.enumerated() {
                b.backgroundColor = k == i ? Self.ink : UIColor(white: 0, alpha: 0.85)
                b.setTitleColor(k == i ? .black : Self.ink, for: .normal)
            }
        }
        showPage(i)
        if i != from && !section.isHidden {
            rise([pages[i]], dx: i > from ? 50 : -50, delay: 0, step: 0, duration: 0.5)
            staggerRows(delay: 0.04)
        }
    }

    // the rows of the shown page come in one after another
    private func staggerRows(delay: Double) {
        guard shownPage >= 0 else { return }
        rise(stackOf(pages[shownPage]).arrangedSubviews, dx: 26, delay: delay, step: 0.03, duration: 0.55)
    }

    private func openSection(_ k: Kind) {
        shownKind = k
        setTab(k.title)
        tabBar.isHidden = k != .settings
        defaultsButton.isHidden = k != .settings
        playModButton.isHidden = k != .mods
        cue(.open)
        switch k {
        case .settings: showTab(settingsTab)
        case .news: showPage(3)
        case .about: showPage(4)
        case .mods: showPage(5)
        }
        section.isHidden = false
        section.alpha = 1
        // the menu slides away to the left, the frame comes in from the right, the title is painted in
        UIView.animate(withDuration: 0.38, delay: 0, options: [.curveEaseIn]) {
            self.home.alpha = 0
            self.home.transform = CGAffineTransform(translationX: -60, y: 0)
            self.version.alpha = 0
        }
        rise([frameView, tabBar, pages[shownPage], descLabel], dx: 70, delay: 0.12, step: 0.03, duration: 0.75)
        wipeIn(tabBanner, duration: 0.55, delay: 0.3)
        rise([tabLabel], dx: -12, delay: 0.42, step: 0)
        rise([backButton, defaultsButton, playModButton], dx: 0, dy: 14, delay: 0.45, step: 0.05)
        staggerRows(delay: 0.3)
    }

    @objc private func back() {
        cue(.back)
        UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseIn]) {
            self.section.alpha = 0
            self.frameView.transform = CGAffineTransform(translationX: 50, y: 0)
        } completion: { _ in
            self.section.isHidden = true
            self.frameView.transform = .identity
            self.shownPage = -1
            self.shownKind = nil
        }
        UIView.animate(withDuration: 0.6, delay: 0.15, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2, options: []) {
            self.home.alpha = 1
            self.home.transform = .identity
            self.version.alpha = 1
        }
        select(0, animated: false)
        placeBox(animated: false)
    }

    @objc private func resetPage() {
        guard shownKind == .settings, shownPage >= 0 && shownPage < 3 else { return }
        cue(.confirm)
        for r in rowsByPage[shownPage] { r.reset() }
        if shownPage == 0 { relabelAll() }
        focus(focusedRow)
    }

    private func focus(_ r: OptionRow?) {
        focusedRow?.picked = false
        focusedRow = r
        r?.picked = true
        descLabel.text = r?.line() ?? ""
    }

    // ---- pages and rows ----
    private func page() -> UIScrollView {
        let sc = UIScrollView()
        sc.translatesAutoresizingMaskIntoConstraints = false
        sc.showsVerticalScrollIndicator = true
        sc.indicatorStyle = .white
        sc.alwaysBounceVertical = true
        let st = UIStackView()
        st.axis = .vertical
        st.spacing = 0
        st.translatesAutoresizingMaskIntoConstraints = false
        sc.addSubview(st)
        section.insertSubview(sc, aboveSubview: frameView)
        NSLayoutConstraint.activate([
            sc.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: 12),
            sc.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: -12),
            sc.topAnchor.constraint(equalTo: frameView.topAnchor, constant: 58),
            sc.bottomAnchor.constraint(equalTo: descLabel.topAnchor, constant: -8),
            st.topAnchor.constraint(equalTo: sc.contentLayoutGuide.topAnchor),
            st.bottomAnchor.constraint(equalTo: sc.contentLayoutGuide.bottomAnchor),
            st.leadingAnchor.constraint(equalTo: sc.frameLayoutGuide.leadingAnchor),
            st.trailingAnchor.constraint(equalTo: sc.frameLayoutGuide.trailingAnchor),
        ])
        pages.append(sc)
        return sc
    }

    private func stackOf(_ p: UIScrollView) -> UIStackView { p.subviews.compactMap { $0 as? UIStackView }.first! }

    private func addRow(_ p: UIScrollView, _ r: OptionRow) {
        r.onFocus = { [weak self, weak r] in
            if self?.focusedRow !== r { self?.cue(.move) }
            self?.focus(r)
        }
        r.onChange = { [weak self, weak r] in
            self?.cue(.change)
            self?.focus(r)
        }
        stackOf(p).addArrangedSubview(r)
    }

    private func choice(_ p: UIScrollView, _ text: (String, String), key: String, _ values: [(String, String)], def: Int,
                        sub: (String, String)? = nil, subFn: (() -> String)? = nil, changed: (() -> Void)? = nil) {
        let r = OptionRow()
        r.count = values.count
        r.read = { [unowned self] in min(values.count - 1, max(0, d.object(forKey: key) as? Int ?? def)) }
        r.write = { [unowned self] i in d.set(i, forKey: key); changed?() }
        r.defaultIndex = def
        r.text = { [unowned self] i in t(values[i].0, values[i].1) }
        r.line = { [unowned self] in subFn?() ?? sub.map { t($0.0, $0.1) } ?? "" }
        bind { [unowned self, unowned r] in r.title = t(text.0, text.1); r.refresh() }
        addRow(p, r)
    }

    private func toggle(_ p: UIScrollView, _ text: (String, String), sub: (String, String)?, key: String, def: Bool, changed: ((Bool) -> Void)? = nil) {
        let r = OptionRow()
        r.count = 2
        r.read = { [unowned self] in (d.object(forKey: key) as? Bool ?? def) ? 1 : 0 }
        r.write = { [unowned self] i in d.set(i == 1, forKey: key); changed?(i == 1) }
        r.defaultIndex = def ? 1 : 0
        r.text = { [unowned self] i in i == 1 ? t("Вкл", "On") : t("Выкл", "Off") }
        r.line = { [unowned self] in sub.map { t($0.0, $0.1) } ?? "" }
        bind { [unowned self, unowned r] in r.title = t(text.0, text.1); r.refresh() }
        addRow(p, r)
    }

    private func slider(_ p: UIScrollView, _ text: (String, String), key: String, min lo: Double, max hi: Double, step: Double, def: Double,
                        format: String, scale: Double = 1) {
        let n = Int(((hi - lo) / step).rounded()) + 1
        let r = OptionRow()
        r.count = n
        r.read = { [unowned self] in
            let v = d.object(forKey: key) as? Double ?? def
            return Swift.min(n - 1, Swift.max(0, Int(((v - lo) / step).rounded())))
        }
        r.write = { [unowned self] i in d.set(lo + Double(i) * step, forKey: key) }
        r.defaultIndex = Int(((def - lo) / step).rounded())
        r.text = { i in String(format: format, (lo + Double(i) * step) * scale) }
        r.wraps = false
        r.line = { [unowned self] in t("Стрелками ◄ ► меньше или больше", "◄ ► for less or more") }
        bind { [unowned self, unowned r] in r.title = t(text.0, text.1); r.refresh() }
        addRow(p, r)
    }

    // ---- appearance: a slow fade, as the game's menus ----
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // the game's menu background from the player's copy; the drawn city when it is not there
        let game = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("game/pc/sds")
        if video.open(game.appendingPathComponent("video/MenuBackground.bik").path) {
            blur.isHidden = true
            veil.backgroundColor = UIColor(white: 0, alpha: 0.18)
            video.play()
            UIView.animate(withDuration: 1.4, delay: 0, options: .curveEaseOut) { self.video.alpha = 1 }
        } else {
            sideShade.isHidden = true
            city.start()
            city.focus(true)
            UIView.animate(withDuration: 1.4, delay: 0, options: .curveEaseOut) { self.city.alpha = 1 }
        }
        if d.object(forKey: "launcherMusic") as? Bool ?? true { setMusic(true) }
        placeBox(animated: false)
        introMotion()
    }

    // ---- motion: the ink stroke is painted in, the rest follows it ----
    private func wipeIn(_ v: UIView, duration: Double, delay: Double) {
        v.layoutIfNeeded()
        let m = CALayer()
        m.backgroundColor = UIColor.black.cgColor
        m.anchorPoint = CGPoint(x: 0, y: 0.5)
        m.frame = v.bounds.insetBy(dx: -20, dy: -20)
        v.layer.mask = m
        let a = CABasicAnimation(keyPath: "bounds.size.width")
        a.fromValue = 0
        a.toValue = m.bounds.width
        a.duration = duration
        a.beginTime = CACurrentMediaTime() + delay
        a.fillMode = .backwards
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1)
        m.add(a, forKey: "wipe")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + duration + 0.05) { v.layer.mask = nil }
    }

    private func rise(_ views: [UIView], dx: CGFloat, dy: CGFloat = 0, delay: Double, step: Double, duration: Double = 0.7) {
        for (k, v) in views.enumerated() {
            v.alpha = 0
            v.transform = CGAffineTransform(translationX: dx, y: dy)
            UIView.animate(withDuration: duration, delay: delay + Double(k) * step, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.2,
                           options: [.allowUserInteraction]) {
                v.alpha = 1
                v.transform = .identity
            }
        }
    }

    private func introMotion() {
        home.alpha = 1
        version.alpha = 0
        wipeIn(titleBanner, duration: 0.8, delay: 0.25)
        rise([titleLabel], dx: -16, delay: 0.55, step: 0, duration: 0.9)
        rise(items, dx: -36, delay: 0.75, step: 0.07)
        box.alpha = 0
        UIView.animate(withDuration: 0.5, delay: 0.95) { self.box.alpha = 1 }
        rise([newsFrame, newsBody, newsTap], dx: 40, delay: 1.0, step: 0, duration: 0.9)
        wipeIn(newsTab, duration: 0.6, delay: 1.15)
        rise([newsTabLabel], dx: -10, delay: 1.3, step: 0)
        UIView.animate(withDuration: 0.8, delay: 1.4) { self.version.alpha = 1 }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sideShade.frame = view.bounds
        CATransaction.commit()
        placeBox(animated: false)
    }

    // ---- the title theme (music/Menu/Mafia_2_Title_Menu_Theme.fsb of the player's copy) ----
    // An FSB4 bank holding one MPEG layer 3 sample whose frames FMOD pads to its own alignment: the frames are
    // collected by their headers into a plain MP3 that AVAudioPlayer plays, looping.
    private func setMusic(_ on: Bool) {
        if !on {
            music?.setVolume(0, fadeDuration: 0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.music?.stop(); self?.music = nil }
            return
        }
        guard music == nil else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("game/pc/sds/music/Menu/Mafia_2_Title_Menu_Theme.fsb")
        guard let fsb = try? Data(contentsOf: url), let mp3 = Self.mp3(fromFSB: fsb),
              let p = try? AVAudioPlayer(data: mp3, fileTypeHint: AVFileType.mp3.rawValue) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        p.numberOfLoops = -1
        p.volume = 0
        p.play()
        p.setVolume(0.75, fadeDuration: 2.5)
        music = p
    }

    static func mp3(fromFSB d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 48, b[0] == 0x46, b[1] == 0x53, b[2] == 0x42, b[3] == 0x34 else { return nil }  // "FSB4"
        let headers = Int(b[8]) | Int(b[9]) << 8 | Int(b[10]) << 16 | Int(b[11]) << 24
        let rates = [44100, 48000, 32000, 0], kbps = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
        var out = Data()
        var i = 48 + headers, frames = 0
        while i + 4 <= b.count {
            if b[i] == 0xFF, b[i + 1] & 0xE0 == 0xE0 {
                let br = kbps[Int(b[i + 2] >> 4)] * 1000, sr = rates[Int((b[i + 2] >> 2) & 3)]
                if br > 0, sr > 0 {
                    let len = 144 * br / sr + Int((b[i + 2] >> 1) & 1)
                    if i + len > b.count { break }
                    out.append(contentsOf: b[i..<(i + len)])
                    i += len
                    frames += 1
                    continue
                }
            }
            i += 1
        }
        return frames > 100 ? out : nil
    }

    // ---- feedback: a sound (Звуки меню) and a touch (Вибрация) for every step in the menus ----
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private func cue(_ c: LauncherSound.Cue) {
        LauncherSound.shared.play(c)
        guard d.object(forKey: "vibration") as? Bool ?? true else { return }
        switch c {
        case .move: haptic.selectionChanged()
        case .change: rigid.impactOccurred(intensity: 0.45)
        case .open: soft.impactOccurred(intensity: 0.8)
        case .back: rigid.impactOccurred(intensity: 0.6)
        case .confirm: soft.impactOccurred(intensity: 1)
        case .start:
            heavy.impactOccurred()
            TouchOverlay.rumble(strength: 0.55)  // the engine catches: a short rumble into the black
        }
    }

    // ---- start: to black, then the game ----
    private func start() {
        guard !leaving else { return }
        leaving = true
        cue(.start)
        let black = UIView(frame: view.bounds)
        black.backgroundColor = .black
        black.alpha = 0
        view.addSubview(black)
        music?.setVolume(0, fadeDuration: 0.55)
        UIView.animate(withDuration: 0.5, delay: 0.1, options: .curveEaseIn) { black.alpha = 1 } completion: { _ in
            self.music?.stop()
            self.music = nil
            LauncherSound.shared.stop()
            self.video.stop()
            self.city.stop()
            self.done = true
        }
    }

    /// The cut-content mod's outfits: the game's model name, then its name in Russian and English. Only models checked
    /// on the bench (m2_mod_cut.cpp kOutfits); VITNAH_T, for one, crashes the game.
    static let modCutOutfits: [(String, String, String)] = [
        ("RTRD1", "Rags to Riches 1", "Rags to Riches 1"), ("RTRD2", "Rags to Riches 2", "Rags to Riches 2"),
        ("RTRH", "Rags to Riches 3", "Rags to Riches 3"), ("RTRKSL", "Rags to Riches 4", "Rags to Riches 4"),
        ("RTRL1", "Rags to Riches 5", "Rags to Riches 5"), ("RTRL2", "Rags to Riches 6", "Rags to Riches 6"),
        ("RTRPRA", "Rags to Riches 7", "Rags to Riches 7"), ("RTRVEZ", "Rags to Riches 8", "Rags to Riches 8"),
        ("VITTEL_KAB", "Вито: весь в чёрном", "Vito: all in black"), ("VITUKL_KN", "Вито: рабочий", "Vito: overalls"),
        ("JOED1", "Джо 1", "Joe 1"), ("JOEL1", "Джо 2", "Joe 2"), ("JOEH", "Джо 3", "Joe 3"), ("JOEPRA", "Джо 4", "Joe 4"),
        ("JOED2", "Джо 5", "Joe 5"), ("JOEL2", "Джо 6", "Joe 6"), ("JOEKSL", "Джо 7", "Joe 7"),
    ]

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
        setenv("MAFIA2RE_LOAD_GOVERNOR", "0", 1)  // lowered traffic/LOD/cloth without raising the frame rate (1.2 log)
        setenv("MAFIA2RE_SKIP_LOGOS", (d.object(forKey: "skipLogos") as? Bool ?? true) ? "1" : "0", 1)
        setenv("MAFIA2RE_FPS_STABLE", (d.object(forKey: "fpsStable") as? Bool ?? true) ? "1" : "0", 1)
        // textures of 1024+ one mip level smaller (d3d9.cpp PlanTexture): their top level is hardly sampled at 540p / 720p
        if (d.object(forKey: "textureSave") as? Int ?? 0) == 0 {
            setenv("MAFIA2RE_TEXTURE_SKIP_MIPS", "1", 1)
            setenv("MAFIA2RE_TEXTURE_SKIP_MIN_SIZE", "1024", 1)
        } else {
            setenv("MAFIA2RE_TEXTURE_SKIP_MIPS", "0", 1)
        }
        setenv("MAFIA2RE_RADAR_CORNER", (d.object(forKey: "radarCorner") as? Int ?? 1) == 1 ? "1" : "0", 1)
        setenv("MAFIA2RE_STATS", (d.object(forKey: "stats") as? Bool ?? true) ? "1" : "0", 1)
        // the cut-content mod: off unless switched on here
        let mod = d.bool(forKey: "modCut")
        setenv("MAFIA2RE_MOD_CUT_CONTENT", mod ? "1" : "0", 1)
        setenv("MAFIA2RE_MOD_CUT_FREERIDE", "0", 1)  // the story under Play; the free ride starts only from МОДЫ
        let outfit = d.object(forKey: "modCutOutfit") as? Int ?? 0
        setenv("MAFIA2RE_MOD_CUT_OUTFIT", mod && outfit >= 1 && outfit <= Self.modCutOutfits.count ? Self.modCutOutfits[outfit - 1].0 : "", 1)
        setenv("MAFIA2RE_MOD_CUT_AUTOSTART", "0", 1)
        if freeRide {
            // The Free Ride button: the mod on for this start, straight through the menus into the free ride
            // (m2_mod_cut.cpp ModCutAutostart), in a profile of its own: the free ride saves over Continue, and the
            // story's save must stay where it is. The settings (profile.dat) are copied over once.
            setenv("MAFIA2RE_MOD_CUT_CONTENT", "1", 1)
            setenv("MAFIA2RE_MOD_CUT_FREERIDE", "1", 1)
            setenv("MAFIA2RE_MOD_CUT_AUTOSTART", "1", 1)
            setenv("MAFIA2RE_MOD_CUT_OUTFIT", outfit >= 1 && outfit <= Self.modCutOutfits.count ? Self.modCutOutfits[outfit - 1].0 : "", 1)
            let fm = FileManager.default
            let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let ride = support.appendingPathComponent("userdata-freeride")
            let saves = "2K Games/Mafia II/Saves/0"
            let profile = ride.appendingPathComponent(saves + "/profile.dat")
            try? fm.createDirectory(at: ride.appendingPathComponent(saves), withIntermediateDirectories: true)
            if d.object(forKey: "freeRideFresh") as? Int ?? 0 == 1 {
                // Start over: the free ride's saves go (never the story's: they are in another folder), the settings stay
                let dir = ride.appendingPathComponent(saves)
                for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f != "profile.dat" {
                    try? fm.removeItem(at: dir.appendingPathComponent(f))
                }
                d.set(0, forKey: "freeRideFresh")
            }
            if !fm.fileExists(atPath: profile.path) {
                try? fm.copyItem(at: support.appendingPathComponent("userdata/" + saves + "/profile.dat"), to: profile)
            }
            setenv("MAFIA2RE_USERDATA_DIR", ride.path, 1)
        }
        return Int32(d.object(forKey: "gameLanguage") as? Int ?? 0)
    }
}

/// A row of the game's options tables: the name on the left, ◄ value ► on the right. A tap on the row picks it
/// (its line shows at the bottom of the frame), a tap on the right half steps the value forward, on the arrows
/// either way.
final class OptionRow: UIControl {
    var title = "" { didSet { name.text = title } }
    var count = 2
    var wraps = true
    var defaultIndex = 0
    var read: () -> Int = { 0 }
    var write: (Int) -> Void = { _ in }
    var text: (Int) -> String = { "\($0)" }
    var line: () -> String = { "" }
    var onFocus: (() -> Void)?
    var onChange: (() -> Void)?
    var picked = false { didSet { band.alpha = picked ? 1 : 0; leftArrow.alpha = picked ? 1 : 0.0; rightArrow.alpha = picked ? 1 : 0.0 } }

    private let name = UILabel()
    private let value = UILabel()
    private let leftArrow = UILabel()
    private let rightArrow = UILabel()
    private let band = UIView()

    init() {
        super.init(frame: .zero)
        band.backgroundColor = UIColor(white: 1, alpha: 0.09)
        band.alpha = 0
        name.font = LauncherController.table(17)
        name.textColor = LauncherController.ink
        value.font = LauncherController.table(17, .medium)
        value.textColor = LauncherController.ink
        value.textAlignment = .center
        for a in [leftArrow, rightArrow] {
            a.font = .systemFont(ofSize: 13)
            a.textColor = LauncherController.ink
            a.alpha = 0
        }
        leftArrow.text = "◄"
        rightArrow.text = "►"
        for v in [band, name, leftArrow, value, rightArrow] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),
            band.leadingAnchor.constraint(equalTo: leadingAnchor), band.trailingAnchor.constraint(equalTo: trailingAnchor),
            band.topAnchor.constraint(equalTo: topAnchor, constant: 2), band.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: leftArrow.leadingAnchor, constant: -12),
            rightArrow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            rightArrow.centerYAnchor.constraint(equalTo: centerYAnchor),
            value.trailingAnchor.constraint(equalTo: rightArrow.leadingAnchor, constant: -10),
            value.centerYAnchor.constraint(equalTo: centerYAnchor),
            value.widthAnchor.constraint(equalToConstant: 150),
            leftArrow.trailingAnchor.constraint(equalTo: value.leadingAnchor, constant: -10),
            leftArrow.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() { value.text = text(read()) }

    func reset() { write(defaultIndex); refresh() }

    private func step(_ by: Int) {
        var i = read() + by
        if wraps { i = (i + count) % count } else { i = min(count - 1, max(0, i)) }
        guard i != read() else { return }
        write(i)
        refresh()
        UIView.transition(with: value, duration: 0.15, options: .transitionCrossDissolve, animations: nil)
        onChange?()
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        super.endTracking(touch, with: event)
        guard let touch, bounds.contains(touch.location(in: self)) else { return }
        let x = touch.location(in: self).x
        let wasFocused = picked
        onFocus?()
        if x < leftArrow.frame.maxX + 8 && x > leftArrow.frame.minX - 30 { step(-1) }
        else if x > value.frame.minX - 8 || wasFocused { step(1) }
    }
}

/// A stroke of black ink with ragged ends and a few drips, as behind the game's menu titles. Drawn once from a
/// fixed seed (the same shape every start); `trail` adds the thin stroke running out to the right.
/// The game's menu background video (Bink, decoded by the host's FFmpeg: menu_video.cpp), drawn frame by frame
/// into a layer at the video's rate, looping, aspect-filled. Decoding runs off the main thread.
final class MenuVideoView: UIView {
    private var handle: UnsafeMutableRawPointer?
    private var w = 0, h = 0
    private var fps = 30.0
    private var link: CADisplayLink?
    private let queue = DispatchQueue(label: "menu-video", qos: .userInitiated)
    private var busy = false
    private var buffer: UnsafeMutablePointer<UInt8>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.contentsGravity = .resizeAspectFill
        clipsToBounds = true
        backgroundColor = .black
    }
    required init?(coder: NSCoder) { fatalError() }

    func open(_ path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        var vw: Int32 = 0, vh: Int32 = 0
        var f = 0.0
        guard let hd = m2_menu_video_open(path, &vw, &vh, &f), vw > 0, vh > 0 else { return false }
        handle = hd
        w = Int(vw); h = Int(vh); fps = f
        buffer = .allocate(capacity: w * h * 4)
        return true
    }

    func play() {
        guard handle != nil, link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(fps, 30)), maximum: Float(fps), preferred: Float(fps))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        guard !busy, let hd = handle, let buf = buffer else { return }
        busy = true
        let (w, h) = (self.w, self.h)
        queue.async { [weak self] in
            var image: CGImage?
            if m2_menu_video_frame(hd, buf, Int32(w * 4)) != 0,
               let ctx = CGContext(data: buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                image = ctx.makeImage()
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let image {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.layer.contents = image
                    CATransaction.commit()
                }
                self.busy = false
            }
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        let hd = handle, buf = buffer
        handle = nil
        buffer = nil
        queue.async {
            if let hd { m2_menu_video_close(hd) }
            buf?.deallocate()
        }
    }
}

/// A panel of the launcher's news and about pages: a dark plate with a thin worn edge, a header strip with the title
/// (and a tag such as NEW), the lines as a list. In the spirit of the panels of old PC shooters' menus.
final class PanelCard: UIView {
    private let header = UIView()
    private let title = UILabel()
    private let badge = UILabel()
    private let body = UILabel()
    private let accent = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.07, green: 0.07, blue: 0.075, alpha: 0.88)
        layer.borderColor = UIColor(white: 0.85, alpha: 0.22).cgColor
        layer.borderWidth = 1
        header.backgroundColor = UIColor(white: 0, alpha: 0.55)
        accent.backgroundColor = UIColor(red: 0.78, green: 0.16, blue: 0.12, alpha: 1)
        title.font = LauncherController.serif(17)
        title.textColor = LauncherController.ink
        badge.font = LauncherController.table(11, .bold)
        badge.textColor = .black
        badge.backgroundColor = LauncherController.ink
        badge.textAlignment = .center
        body.numberOfLines = 0
        for v in [header, accent, title, badge, body] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor), header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor), header.heightAnchor.constraint(equalToConstant: 34),
            accent.leadingAnchor.constraint(equalTo: leadingAnchor), accent.topAnchor.constraint(equalTo: topAnchor),
            accent.widthAnchor.constraint(equalToConstant: 3), accent.heightAnchor.constraint(equalToConstant: 34),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            badge.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.widthAnchor.constraint(equalTo: badge.widthAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            body.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            body.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(title t: String, tag g: String?, lines: [String]) {
        title.attributedText = NSAttributedString(string: t, attributes: [.kern: 1.2, .font: LauncherController.serif(17), .foregroundColor: LauncherController.ink])
        badge.text = g.map { "  \($0)  " }
        badge.isHidden = g == nil
        let p = NSMutableParagraphStyle()
        p.paragraphSpacing = 5
        p.headIndent = 16
        let s = NSMutableAttributedString()
        for (k, l) in lines.enumerated() {
            s.append(NSAttributedString(string: (k == 0 ? "" : "\n") + "▪︎  " + l,
                                        attributes: [.font: LauncherController.table(15), .foregroundColor: LauncherController.ink, .paragraphStyle: p]))
        }
        body.attributedText = s
    }
}

final class InkBanner: UIView {
    private let shape = CAShapeLayer()
    private var seed: UInt64
    private let trail: Bool

    init(seed: UInt64, trail: Bool) {
        self.seed = seed &* 0x9E3779B97F4A7C15 | 1
        self.trail = trail
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        shape.fillColor = UIColor(white: 0.02, alpha: 0.93).cgColor
        layer.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rnd(_ s: inout UInt64) -> CGFloat {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((s >> 33) % 100000) / 100000
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var s = seed
        let w = bounds.width, h = bounds.height
        let body = trail ? w * 0.78 : w
        let p = UIBezierPath()
        // top edge, left to right, slightly wavy
        p.move(to: CGPoint(x: 6, y: h * 0.12))
        var x: CGFloat = 6
        while x < body - 8 { x += 6 + rnd(&s) * 10; p.addLine(to: CGPoint(x: min(x, body - 8), y: h * 0.08 + rnd(&s) * h * 0.1)) }
        // ragged right end
        for k in 0..<13 { let y = h * (0.1 + 0.8 * CGFloat(k) / 12); p.addLine(to: CGPoint(x: body - 6 - rnd(&s) * 7 - sin(CGFloat(k) * 0.5) * 4, y: y)) }
        // bottom edge back, with a couple of drips
        x = body - 8
        while x > 8 {
            x -= 6 + rnd(&s) * 10
            let drip = rnd(&s) > 0.95 ? h * (0.05 + rnd(&s) * 0.08) : 0
            p.addLine(to: CGPoint(x: max(x, 8), y: h * 0.86 + rnd(&s) * h * 0.08 + drip))
        }
        // ragged left end
        for k in 0..<13 { let y = h * (0.9 - 0.8 * CGFloat(k) / 12); p.addLine(to: CGPoint(x: 2 + rnd(&s) * 6 + sin(CGFloat(k) * 0.6) * 3, y: y)) }
        p.close()
        if trail {  // a dry thin stroke running out to the right
            let t = UIBezierPath()
            let y0 = h * 0.62
            t.move(to: CGPoint(x: body - 20, y: y0 - 2))
            t.addCurve(to: CGPoint(x: w, y: y0 + 2), controlPoint1: CGPoint(x: body + (w - body) * 0.3, y: y0 - 5), controlPoint2: CGPoint(x: body + (w - body) * 0.7, y: y0 + 4))
            t.addLine(to: CGPoint(x: w - 30, y: y0 + 4))
            t.addCurve(to: CGPoint(x: body - 20, y: y0 + 3), controlPoint1: CGPoint(x: body + (w - body) * 0.6, y: y0 + 6), controlPoint2: CGPoint(x: body + (w - body) * 0.3, y: y0 + 1))
            t.close()
            p.append(t)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = p.cgPath
        CATransaction.commit()
    }
}

/// The options screens' frame: a dark translucent box with a worn, uneven edge.
final class RoughFrame: UIView {
    private let fill = CAShapeLayer()
    private let edge = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        fill.fillColor = UIColor(red: 0.10, green: 0.11, blue: 0.12, alpha: 0.82).cgColor
        edge.fillColor = nil
        edge.strokeColor = UIColor(white: 0.85, alpha: 0.35).cgColor
        edge.lineWidth = 1.5
        layer.addSublayer(fill)
        layer.addSublayer(edge)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.6
        layer.shadowRadius = 16
        layer.shadowOffset = .zero
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        var s: UInt64 = 0x2B7E1516
        func r() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) % 1000) / 1000 }
        let w = bounds.width, h = bounds.height
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 0, y: 0))
        var x: CGFloat = 0
        while x < w { x += 10 + r() * 20; p.addLine(to: CGPoint(x: min(x, w), y: r() * 3 - 1)) }
        var y: CGFloat = 0
        while y < h { y += 10 + r() * 20; p.addLine(to: CGPoint(x: w - r() * 3 + 1, y: min(y, h))) }
        while x > 0 { x -= 10 + r() * 20; p.addLine(to: CGPoint(x: max(x, 0), y: h - r() * 3 + 1)) }
        while y > 0 { y -= 10 + r() * 20; p.addLine(to: CGPoint(x: r() * 3 - 1, y: max(y, 0))) }
        p.close()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.path = p.cgPath
        edge.path = p.cgPath
        layer.shadowPath = p.cgPath
        CATransaction.commit()
    }
}

/// The launcher's background: a harbour city at sunset in 3D, built from code (SceneKit) — skyline blocks with lit
/// windows, a tall tower with a spire, a suspension bridge with deck lights, a reflecting bay, the sun with bloom,
/// drifting clouds, a few boats, and a camera that glides slowly and leans with the phone (device motion).
/// Stopped and freed before the game starts, so the GPU and memory are the game's.
final class LauncherCity: SCNView {
    private let rig = SCNNode()
    private let cam = SCNNode()
    private let motion = CMMotionManager()
    private var seed: UInt64 = 0x1945

    override init(frame: CGRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        backgroundColor = .black
        antialiasingMode = .multisampling2X
        preferredFramesPerSecond = 60
        isUserInteractionEnabled = false
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rnd() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((seed >> 33) % 100000) / 100000
    }

    // ---- textures drawn in code ----
    private static func sky() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 512)).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let colors = [UIColor(red: 0.07, green: 0.07, blue: 0.10, alpha: 1), UIColor(red: 0.22, green: 0.16, blue: 0.16, alpha: 1),
                          UIColor(red: 0.62, green: 0.36, blue: 0.20, alpha: 1), UIColor(red: 0.98, green: 0.72, blue: 0.42, alpha: 1),
                          UIColor(red: 0.30, green: 0.18, blue: 0.12, alpha: 1)].map { $0.cgColor } as CFArray
            let g = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 0.35, 0.58, 0.70, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 512), options: [])
        }
    }

    private func windows(lit: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 128)).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 128))
            for row in 0..<16 {
                for col in 0..<8 where rnd() < lit {
                    let warm = rnd()
                    UIColor(red: 1, green: 0.62 + warm * 0.25, blue: 0.28 + warm * 0.25, alpha: 0.55 + rnd() * 0.45).setFill()
                    ctx.fill(CGRect(x: col * 8 + 2, y: row * 8 + 2, width: 4, height: 5))
                }
            }
        }
    }

    private func cloud() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 512, height: 160)).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            for _ in 0..<26 {
                let r = 30 + rnd() * 60
                let c = CGPoint(x: 60 + rnd() * 390, y: 60 + rnd() * 50)
                let g = CGGradient(colorsSpace: cs, colors: [UIColor(white: 1, alpha: 0.22).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
                ctx.cgContext.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
            }
        }
    }

    private static func glow() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let g = CGGradient(colorsSpace: cs, colors: [UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1).cgColor,
                                                         UIColor(red: 1, green: 0.55, blue: 0.25, alpha: 0.35).cgColor,
                                                         UIColor(red: 1, green: 0.4, blue: 0.2, alpha: 0).cgColor] as CFArray, locations: [0, 0.25, 1])!
            ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: 128, y: 128), endRadius: 128, options: [])
        }
    }

    private func dark(_ w: CGFloat = 0.05) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor(red: w, green: w * 0.9, blue: w * 1.1, alpha: 1)
        m.lightingModel = .lambert
        return m
    }

    // ---- the scene ----
    private func build() {
        let scene = SCNScene()
        self.scene = scene
        scene.background.contents = Self.sky()
        scene.fogStartDistance = 180
        scene.fogEndDistance = 1500
        scene.fogColor = UIColor(red: 0.55, green: 0.34, blue: 0.22, alpha: 1)
        scene.fogDensityExponent = 1.4

        let camera = SCNCamera()
        camera.zFar = 2000
        camera.fieldOfView = 48
        camera.wantsHDR = true
        camera.bloomIntensity = 1.4
        camera.bloomThreshold = 0.75
        camera.bloomBlurRadius = 14
        camera.vignettingIntensity = 0.7
        camera.vignettingPower = 1.2
        camera.wantsExposureAdaptation = false
        cam.camera = camera
        rig.position = SCNVector3(-30, 6, 40)
        rig.addChildNode(cam)
        cam.eulerAngles = SCNVector3(0.04, 0.12, 0)
        scene.rootNode.addChildNode(rig)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.color = UIColor(red: 1, green: 0.72, blue: 0.45, alpha: 1)
        sun.light!.intensity = 700
        sun.eulerAngles = SCNVector3(-0.15, 0.6, 0)
        scene.rootNode.addChildNode(sun)
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light!.type = .ambient
        amb.light!.color = UIColor(red: 0.35, green: 0.28, blue: 0.30, alpha: 1)
        amb.light!.intensity = 250
        scene.rootNode.addChildNode(amb)

        // the bay
        let floor = SCNFloor()
        floor.reflectivity = 0.45
        floor.reflectionFalloffEnd = 60
        floor.reflectionResolutionScaleFactor = 0.5
        let water = SCNMaterial()
        water.diffuse.contents = UIColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1)
        water.lightingModel = .blinn
        water.specular.contents = UIColor(red: 1, green: 0.7, blue: 0.4, alpha: 1)
        water.shininess = 40
        floor.materials = [water]
        scene.rootNode.addChildNode(SCNNode(geometry: floor))

        // the sun and its glow, low over the bridge
        let disc = SCNNode(geometry: SCNSphere(radius: 16))
        let sm = SCNMaterial()
        sm.diffuse.contents = UIColor.black
        sm.emission.contents = UIColor(red: 1, green: 0.88, blue: 0.7, alpha: 1)
        sm.emission.intensity = 2.5
        disc.geometry!.materials = [sm]
        disc.position = SCNVector3(170, 34, -680)
        scene.rootNode.addChildNode(disc)
        let halo = SCNNode(geometry: SCNPlane(width: 520, height: 520))
        let hm = SCNMaterial()
        hm.diffuse.contents = UIColor.black
        hm.emission.contents = Self.glow()
        hm.transparent.contents = Self.glow()
        hm.blendMode = .add
        hm.writesToDepthBuffer = false
        hm.lightingModel = .constant
        halo.geometry!.materials = [hm]
        halo.position = SCNVector3(170, 34, -690)
        halo.constraints = [SCNBillboardConstraint()]
        scene.rootNode.addChildNode(halo)

        // the skyline: blocks with window textures, taller towards the middle
        let tex = (0..<4).map { _ in windows(lit: 0.18 + rnd() * 0.22) }
        let city = SCNNode()
        for _ in 0..<220 {
            let x = -420 + rnd() * 560
            let z = -300 - rnd() * 260
            let mid = 1 - min(1, abs(x + 120) / 260)
            let h = 10 + rnd() * 40 + mid * rnd() * 70
            let w = 6 + rnd() * 12, dpt = 6 + rnd() * 12
            let box = SCNBox(width: w, height: h, length: dpt, chamferRadius: 0)
            let m = dark(0.04 + rnd() * 0.04)
            m.emission.contents = tex[Int(rnd() * 4) % 4]
            m.emission.intensity = 0.9
            m.emission.wrapS = .repeat
            m.emission.wrapT = .repeat
            m.emission.contentsTransform = SCNMatrix4MakeScale(Float(w / 8), Float(h / 16), 1)
            box.materials = [m]
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(x, h / 2, z)
            city.addChildNode(n)
            if h > 75 && rnd() > 0.4 {  // a stepped crown and an antenna
                let crown = SCNNode(geometry: SCNBox(width: w * 0.6, height: 8, length: dpt * 0.6, chamferRadius: 0))
                crown.geometry!.materials = [m]
                crown.position = SCNVector3(x, h + 4, z)
                city.addChildNode(crown)
                let mast = SCNNode(geometry: SCNCylinder(radius: 0.4, height: 14))
                mast.geometry!.materials = [dark()]
                mast.position = SCNVector3(x, h + 15, z)
                city.addChildNode(mast)
                blinker(at: SCNVector3(x, h + 22.5, z), in: city)
            }
        }
        // the tall tower with a spire, in the middle of the skyline
        let tm = dark(0.06)
        tm.emission.contents = tex[0]
        tm.emission.wrapS = .repeat
        tm.emission.wrapT = .repeat
        tm.emission.contentsTransform = SCNMatrix4MakeScale(2, 9, 1)
        var y: CGFloat = 0
        for (w, h) in [(20.0, 90.0), (15.0, 30.0), (11.0, 22.0), (7.0, 14.0)] as [(CGFloat, CGFloat)] {
            let n = SCNNode(geometry: SCNBox(width: w, height: h, length: w, chamferRadius: 0))
            n.geometry!.materials = [tm]
            n.position = SCNVector3(-120, y + h / 2, -360)
            city.addChildNode(n)
            y += h
        }
        let spire = SCNNode(geometry: SCNCone(topRadius: 0, bottomRadius: 2.2, height: 30))
        spire.geometry!.materials = [dark(0.08)]
        spire.position = SCNVector3(-120, y + 15, -360)
        city.addChildNode(spire)
        blinker(at: SCNVector3(-120, y + 31, -360), in: city)
        scene.rootNode.addChildNode(city)

        buildBridge(in: scene.rootNode)

        // clouds drifting high up
        let ct = cloud()
        for i in 0..<7 {
            let p = SCNNode(geometry: SCNPlane(width: 520 + rnd() * 240, height: 140 + rnd() * 60))
            let m = SCNMaterial()
            m.diffuse.contents = UIColor(red: 1, green: 0.72, blue: 0.55, alpha: 1)
            m.transparent.contents = ct
            m.lightingModel = .constant
            m.writesToDepthBuffer = false
            m.isDoubleSided = true
            p.geometry!.materials = [m]
            p.opacity = 0.5 + rnd() * 0.4
            p.position = SCNVector3(-500 + CGFloat(i) * 190, 140 + rnd() * 110, -1000 - rnd() * 100)
            p.runAction(.repeatForever(.sequence([.moveBy(x: 60, y: 0, z: 0, duration: 40 + Double(rnd()) * 30),
                                                  .moveBy(x: -60, y: 0, z: 0, duration: 40 + Double(rnd()) * 30)])))
            scene.rootNode.addChildNode(p)
        }

        // boats crossing the bay
        for i in 0..<3 {
            let boat = SCNNode()
            let hull = SCNNode(geometry: SCNBox(width: 14, height: 2.2, length: 4, chamferRadius: 0.8))
            hull.geometry!.materials = [dark(0.07)]
            boat.addChildNode(hull)
            let cabin = SCNNode(geometry: SCNBox(width: 5, height: 2.5, length: 3, chamferRadius: 0.3))
            let cm = dark(0.06)
            cm.emission.contents = UIColor(red: 1, green: 0.75, blue: 0.45, alpha: 1)
            cm.emission.intensity = 0.4
            cabin.geometry!.materials = [cm]
            cabin.position = SCNVector3(-2, 2.2, 0)
            boat.addChildNode(cabin)
            blinker(at: SCNVector3(4, 3, 0), in: boat, color: UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1), period: 0)
            boat.position = SCNVector3(-150 + CGFloat(i) * 120, 1, -130 - CGFloat(i) * 50)
            let span: CGFloat = 260
            boat.runAction(.repeatForever(.sequence([.moveBy(x: span, y: 0, z: 0, duration: 70 + Double(i) * 15), .moveBy(x: -span, y: 0, z: 0, duration: 0)])))
            boat.runAction(.repeatForever(.sequence([.rotateBy(x: 0.02, y: 0, z: 0.015, duration: 1.6), .rotateBy(x: -0.02, y: 0, z: -0.015, duration: 1.6)])))
            scene.rootNode.addChildNode(boat)
        }

        // a slow glide along the shore
        let glide = SCNAction.sequence([.move(to: SCNVector3(10, 9, 30), duration: 26), .move(to: SCNVector3(-30, 7, 40), duration: 26)])
        glide.timingMode = .easeInEaseOut
        rig.runAction(.repeatForever(glide))
        let turn = SCNAction.sequence([.rotateTo(x: 0, y: -0.10, z: 0, duration: 26), .rotateTo(x: 0, y: 0.0, z: 0, duration: 26)])
        turn.timingMode = .easeInEaseOut
        rig.runAction(.repeatForever(turn))
        isPlaying = true
        rendersContinuously = true
    }

    private func buildBridge(in root: SCNNode) {
        let bridge = SCNNode()
        let steel = dark(0.09)
        let z: CGFloat = -290
        let towers: [CGFloat] = [140, 260]
        for x in towers {
            for dz in [-4.0, 4.0] as [CGFloat] {
                let leg = SCNNode(geometry: SCNBox(width: 3, height: 62, length: 2.5, chamferRadius: 0))
                leg.geometry!.materials = [steel]
                leg.position = SCNVector3(x, 31, z + dz)
                bridge.addChildNode(leg)
            }
            for h in [26.0, 44.0, 60.0] as [CGFloat] {
                let beam = SCNNode(geometry: SCNBox(width: 3, height: 2.5, length: 10.5, chamferRadius: 0))
                beam.geometry!.materials = [steel]
                beam.position = SCNVector3(x, h, z)
                bridge.addChildNode(beam)
            }
            blinker(at: SCNVector3(x, 63.5, z), in: bridge)
        }
        let deck = SCNNode(geometry: SCNBox(width: 300, height: 2.4, length: 9, chamferRadius: 0))
        deck.geometry!.materials = [steel]
        deck.position = SCNVector3(200, 14, z)
        bridge.addChildNode(deck)
        // main cables: sagging between the towers and down to the shore, with hangers
        func cable(_ a: SCNVector3, _ b: SCNVector3, _ r: CGFloat = 0.35) {
            let dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z
            let len = CGFloat(sqrt(dx * dx + dy * dy + dz * dz))
            let n = SCNNode(geometry: SCNCylinder(radius: r, height: len))
            n.geometry!.materials = [steel]
            n.position = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
            n.look(at: b, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 1, 0))
            bridge.addChildNode(n)
        }
        for dz in [-4.0, 4.0] as [CGFloat] {
            let segs = 16
            var prev = SCNVector3(towers[0], 61, z + dz)
            for s in 1...segs {
                let t = CGFloat(s) / CGFloat(segs)
                let x = towers[0] + (towers[1] - towers[0]) * t
                let y = 61 - 4 * 40 * t * (1 - t)
                let p = SCNVector3(x, y, z + dz)
                cable(prev, p)
                if s < segs { cable(SCNVector3(x, y, z + dz), SCNVector3(x, 15, z + dz), 0.12) }
                prev = p
            }
            cable(SCNVector3(towers[0], 61, z + dz), SCNVector3(40, 15, z + dz))
            cable(SCNVector3(towers[1], 61, z + dz), SCNVector3(360, 15, z + dz))
        }
        // deck lights
        let lm = SCNMaterial()
        lm.diffuse.contents = UIColor.black
        lm.emission.contents = UIColor(red: 1, green: 0.78, blue: 0.45, alpha: 1)
        lm.emission.intensity = 2
        let bulb = SCNSphere(radius: 0.45)
        bulb.materials = [lm]
        var x: CGFloat = 40
        while x < 360 {
            for dz in [-4.6, 4.6] as [CGFloat] {
                let b = SCNNode(geometry: bulb)
                b.position = SCNVector3(x, 16, z + dz)
                bridge.addChildNode(b)
            }
            x += 9
        }
        root.addChildNode(bridge)
    }

    private func blinker(at p: SCNVector3, in parent: SCNNode, color: UIColor = UIColor(red: 1, green: 0.15, blue: 0.1, alpha: 1), period: Double = 1.4) {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.black
        m.emission.contents = color
        m.emission.intensity = 3
        let n = SCNNode(geometry: SCNSphere(radius: 0.7))
        n.geometry!.materials = [m]
        n.position = p
        if period > 0 {
            n.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.1, duration: period / 2), .fadeOpacity(to: 1, duration: period / 2)])))
        }
        parent.addChildNode(n)
    }

    // ---- life ----
    func start() {
        isPlaying = true
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let g = m?.gravity else { return }
            // landscape: lean the camera a little with the phone, eased
            let yaw = Float(max(-0.5, min(0.5, g.y))) * 0.10
            let pitch = Float(max(-0.5, min(0.5, g.z + 0.6))) * 0.06
            let cur = self.cam.eulerAngles
            self.cam.eulerAngles = SCNVector3(cur.x + (0.04 + pitch - cur.x) * 0.15, cur.y + (0.12 + yaw - cur.y) * 0.15, 0)
        }
    }

    /// A settings panel is open: the camera turns a little to the right part of the city.
    func focus(_ on: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 1.2
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        cam.camera?.fieldOfView = on ? 42 : 48
        cam.camera?.focalBlurSampleCount = 0
        SCNTransaction.commit()
    }

    /// "Play": the camera rushes forward over the water.
    func flyIn() {
        rig.removeAllActions()
        let a = SCNAction.move(by: SCNVector3(20, 4, -90), duration: 1.2)
        a.timingMode = .easeIn
        rig.runAction(a)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 1.2
        cam.camera?.fieldOfView = 70
        cam.camera?.bloomIntensity = 3
        SCNTransaction.commit()
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        isPlaying = false
        scene?.rootNode.enumerateChildNodes { n, _ in n.removeAllActions() }
        scene = nil
        removeFromSuperview()
    }
}

/// 1.2.9 changed the bundle identifier (com.mafia2re.ios -> com.dedsec.mafia2). LiveContainer keeps each app's data in
/// its own folder (Documents/Data/Application/<UUID>, this app's HOME), so the renamed app starts with an empty one
/// while the game files, saves and shader caches sit in the old app's. On the first start without a game this moves
/// them over from the old folder (a rename on the same volume: instant, nothing copied) and takes the old launcher
/// settings. Nothing happens once the game is here, or when no old folder holds a game.
func migrateFromOldBundle() {
    let fm = FileManager.default
    let home = URL(fileURLWithPath: NSHomeDirectory())
    let docs = home.appendingPathComponent("Documents")
    guard !fm.fileExists(atPath: docs.appendingPathComponent("game/pc/mafia2.exe").path) else { return }
    let parent = home.deletingLastPathComponent()
    guard let siblings = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) else { return }
    let candidates = siblings.filter {
        $0.standardizedFileURL != home.standardizedFileURL &&
        fm.fileExists(atPath: $0.appendingPathComponent("Documents/game/pc/mafia2.exe").path) &&
        fm.fileExists(atPath: $0.appendingPathComponent("Library/Preferences/com.mafia2re.ios.plist").path)
    }
    guard candidates.count == 1, let old = candidates.first else { return }  // none, or not sure which: leave it
    var log = "migration from \(old.lastPathComponent) to \(home.lastPathComponent)\n"
    for sub in ["Documents", "Library/Application Support", "Library/Caches"] {
        let from = old.appendingPathComponent(sub), to = home.appendingPathComponent(sub)
        try? fm.createDirectory(at: to, withIntermediateDirectories: true)
        for item in (try? fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] {
            let dest = to.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: dest.path) { log += "kept \(sub)/\(item.lastPathComponent) (already here)\n"; continue }
            do { try fm.moveItem(at: item, to: dest); log += "moved \(sub)/\(item.lastPathComponent)\n" }
            catch { log += "FAILED \(sub)/\(item.lastPathComponent): \(error.localizedDescription)\n" }
        }
    }
    if let old = NSDictionary(contentsOf: old.appendingPathComponent("Library/Preferences/com.mafia2re.ios.plist")) as? [String: Any] {
        let d = UserDefaults.standard
        for (k, v) in old where d.object(forKey: k) == nil && !k.hasPrefix("NS") && !k.hasPrefix("Apple") { d.set(v, forKey: k) }
        log += "settings: \(old.count) keys\n"
    }
    try? log.write(to: docs.appendingPathComponent("migration.log"), atomically: true, encoding: .utf8)
    try? "The game moved to the app com.dedsec.mafia2 (folder \(home.lastPathComponent)).\n"
        .write(to: old.appendingPathComponent("Documents/MOVED.txt"), atomically: true, encoding: .utf8)
}

@_cdecl("m2_ios_choose_language")
public func m2IosChooseLanguage() -> Int32 {
    migrateFromOldBundle()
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

/// The launcher's sounds, drawn in code (the game's own menu sounds are not in loose files): a dry tick when the
/// choice moves, a higher one for ◄ ►, a soft paper whoosh when a page opens, a lower tick going back, a felt "thock"
/// to confirm, and a low hit with a rush of air into the black at the start. Quiet, short, mono, made once.
final class LauncherSound {
    static let shared = LauncherSound()
    enum Cue: CaseIterable { case move, change, open, back, confirm, start }

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private var ready = false

    private var enabled: Bool { UserDefaults.standard.object(forKey: "launcherSounds") as? Bool ?? true }

    func play(_ c: Cue) {
        guard enabled else { return }
        if !ready { prepare() }
        guard ready, let b = buffers[c] else { return }
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        let p = players[next]
        next = (next + 1) % players.count
        p.stop()
        p.scheduleBuffer(b, at: nil, options: [])
        p.play()
    }

    func stop() {
        guard ready else { return }
        players.forEach { $0.stop() }
        engine.stop()
    }

    private func prepare() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        for c in Cue.allCases { buffers[c] = render(c) }
        for _ in 0..<4 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        engine.mainMixerNode.outputVolume = 0.8
        engine.prepare()
        ready = (try? engine.start()) != nil
    }

    // ---- synthesis ----
    private func render(_ c: Cue) -> AVAudioPCMBuffer {
        let sr = 44100.0
        let len: Double = [Cue.move: 0.05, .change: 0.04, .open: 0.34, .back: 0.07, .confirm: 0.2, .start: 1.1][c]!
        let n = Int(len * sr)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        let out = b.floatChannelData![0]
        var seed: UInt32 = 0x9E3779B9
        func noise() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(Int32(bitPattern: seed)) / Double(Int32.max) }
        var lp = 0.0, lp2 = 0.0, prev = 0.0, phase = 0.0
        for i in 0..<n {
            let t = Double(i) / sr
            let w = noise()
            var v = 0.0
            switch c {
            case .move, .change, .back:
                // a click: high-passed noise and a short ring, as a typewriter key under a cloth
                let f = c == .change ? 3300.0 : c == .back ? 1100.0 : 2400.0
                let hp = w - prev; prev = w
                v = hp * exp(-t / 0.0018) * 0.22 + sin(2 * .pi * f * t) * exp(-t / (c == .back ? 0.012 : 0.006)) * 0.2
                if c == .back { v += sin(2 * .pi * 520 * t) * exp(-t / 0.02) * 0.12 }
            case .open:
                // a page drawn across felt: low-passed noise whose brightness rises and falls
                let k = t / len
                let env = pow(sin(.pi * min(1, k * 1.15)), 2)
                let a = 0.04 + 0.22 * sin(.pi * k)
                lp += a * (w - lp)
                lp2 += 0.5 * (lp - lp2)
                v = lp2 * env * 0.55
                v += sin(2 * .pi * 1900 * t) * exp(-max(0, t - 0.22) / 0.004) * (t > 0.22 ? 0.05 : 0)
            case .confirm:
                // a felt hammer: a falling low tone and a muted click
                let f = 110 + 90 * exp(-t / 0.03)
                phase += 2 * .pi * f / sr
                v = sin(phase) * exp(-t / 0.05) * 0.5 + (w - prev) * exp(-t / 0.002) * 0.15
                prev = w
            case .start:
                // a low hit and a rush of air, as a film's cut to black
                let f = 46 + 40 * exp(-t / 0.08)
                phase += 2 * .pi * f / sr
                let hit = sin(phase) * exp(-t / 0.32) * 0.75
                lp += 0.06 * (w - lp)
                let air = lp * min(1, t / 0.15) * exp(-t / 0.45) * 0.9
                v = hit + air
            }
            // a few milliseconds of fade at both ends: no pops
            let edge = min(1, Double(i) / 44, Double(n - 1 - i) / 220)
            out[i] = Float(max(-1, min(1, v * edge)))
        }
        return b
    }
}
