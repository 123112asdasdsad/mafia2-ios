// Hooks the native host calls into the Swift shell (src/native/apple_bridge.cpp declares them weak).
import UIKit
import SceneKit
import CoreMotion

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
/// Look: a live 3D harbour city at sunset behind everything (LauncherCity, SceneKit, built in code: no game art in
/// the app), a title on the left with the menu under it, a glass panel that slides in from the right for each
/// section, quick buttons at the top right and rotating tips at the bottom right. Every label follows the chosen
/// language at once.
final class LauncherController: UIViewController {
    var done = false
    private let d = UserDefaults.standard
    private var leaving = false

    static let red = UIColor(red: 0.80, green: 0.12, blue: 0.10, alpha: 1)
    static let ink = UIColor(red: 0.96, green: 0.93, blue: 0.87, alpha: 1)
    static let dim = UIColor(red: 0.96, green: 0.93, blue: 0.87, alpha: 0.55)
    static let gold = UIColor(red: 0.93, green: 0.74, blue: 0.45, alpha: 1)

    // ---- language ----
    private var en: Bool { (d.object(forKey: "gameLanguage") as? Int ?? 0) == 1 }
    private func t(_ ru: String, _ en: String) -> String { self.en ? en : ru }
    private var relabels: [() -> Void] = []
    private func bind(_ f: @escaping () -> Void) { relabels.append(f); f() }

    private func languageChanged() {
        let ui: [UIView] = [left, pill, version] + (panelOpen ? [panel] : [tip])  // the tips stay hidden behind an open panel
        UIView.animate(withDuration: 0.18, animations: { ui.forEach { $0.alpha = 0 } }) { _ in
            self.relabels.forEach { $0() }
            self.view.layoutIfNeeded()
            if !self.rows.isEmpty { self.highlight.frame = self.highlightFrame(self.selected) }
            UIView.animate(withDuration: 0.35) { ui.forEach { $0.alpha = 1 } }
        }
    }

    // ---- views ----
    private let city = LauncherCity(frame: .zero)
    private let shade = CAGradientLayer()
    private let left = UIView()
    private let logo = UIStackView()
    private let subtitle = UILabel()
    private var rows: [MenuRow] = []
    private let highlight = MenuHighlight()
    private var selected = 0
    private let panel = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let panelTitle = UILabel()
    private let panelBody = UIView()
    private var pages: [UIScrollView] = []
    private var panelOpen = false
    private var shownPage = -1
    private let pill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let tip = TipCard()
    private let version = UILabel()
    private let presetHint = UILabel()
    private let resHint = UILabel()
    private let haptic = UISelectionFeedbackGenerator()
    private var chipsByKey: [String: ChipGroup] = [:]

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

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        city.frame = view.bounds
        city.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        city.alpha = 0
        view.addSubview(city)
        // darker on the left, where the title and the menu are, and at the bottom
        shade.colors = [UIColor(white: 0, alpha: 0.88).cgColor, UIColor(white: 0, alpha: 0.55).cgColor, UIColor(white: 0, alpha: 0).cgColor]
        shade.locations = [0, 0.32, 0.62]
        shade.startPoint = CGPoint(x: 0, y: 0.5)
        shade.endPoint = CGPoint(x: 1, y: 0.5)
        view.layer.addSublayer(shade)

        buildLeft()
        buildPanel()
        buildPill()
        tip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tip)
        version.font = .systemFont(ofSize: 12, weight: .medium)
        version.textColor = Self.dim
        version.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(version)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        bind { [unowned self] in version.text = t("Порт Mafia II • версия \(v)", "Mafia II Port • version \(v)") }
        bind { [unowned self] in
            tip.tips = [
                (t("Добро пожаловать в Empire Bay", "Welcome to Empire Bay"), t("Город 1940-х ждёт. Нажмите «Играть».", "The city of the 1940s awaits. Tap Play."), "building.2.fill"),
                (t("Ровные 60 кадров", "A steady 60 fps"), t("Пресет «Быстро» и 540p держат 60 кадров в городе.", "The Fast preset at 540p keeps 60 fps in the city."), "speedometer"),
                (t("Взлом замков", "Lockpicking"), t("Во время взлома появятся кнопки: вверх, вниз, зафиксировать.", "While picking a lock, up / down / set buttons appear."), "lock.open.fill"),
                (t("Мини-карта", "Minimap"), t("Карта и спидометр могут стоять слева вверху: раздел «Управление».", "Map and speedometer can sit at the top left: see Controls."), "map.fill"),
            ]
        }

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 18),
            left.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            left.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -30),
            left.widthAnchor.constraint(equalTo: g.widthAnchor, multiplier: 0.36),
            version.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 20),
            version.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -6),
            panel.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 22),
            panel.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            panel.topAnchor.constraint(equalTo: pill.bottomAnchor, constant: 10),
            panel.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            pill.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            pill.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            pill.heightAnchor.constraint(equalToConstant: 44),
            tip.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            tip.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            tip.widthAnchor.constraint(equalToConstant: 330),
            tip.heightAnchor.constraint(equalToConstant: 84),
        ])
        bind { [unowned self] in updateHints(animated: false) }
        bind { [unowned self] in
            let titles = [("Настройки", "Settings"), ("Управление", "Controls"), ("Графика", "Graphics"), ("Об игре", "About")]
            if shownPage >= 0 { panelTitle.text = t(titles[shownPage].0, titles[shownPage].1) }
        }
        panel.alpha = 0
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = view.bounds
        CATransaction.commit()
        if !rows.isEmpty, highlight.layer.animationKeys() == nil { highlight.frame = highlightFrame(selected) }
    }

    // ---- left: title and menu ----
    private func buildLeft() {
        left.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(left)
        let big = Self.condensed(62, .black)
        let mafia = UILabel()
        mafia.text = "MAFIA"
        mafia.font = big
        mafia.textColor = Self.ink
        let two = UILabel()
        two.text = "II"
        two.font = big
        two.textColor = Self.ink
        two.textAlignment = .center
        two.backgroundColor = Self.red
        two.layer.cornerRadius = 3
        two.clipsToBounds = true
        two.widthAnchor.constraint(equalToConstant: 58).isActive = true
        for l in [mafia, two] {
            l.layer.shadowColor = UIColor.black.cgColor
            l.layer.shadowOpacity = 0.7
            l.layer.shadowRadius = 12
            l.layer.shadowOffset = .zero
        }
        logo.axis = .horizontal
        logo.spacing = 10
        logo.alignment = .center
        logo.addArrangedSubview(mafia)
        logo.addArrangedSubview(two)
        logo.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(logo)
        subtitle.attributedText = NSAttributedString(string: "———   EMPIRE BAY • 1945   ———", attributes: [
            .kern: 3.2, .font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: Self.ink.withAlphaComponent(0.8)])
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(subtitle)

        let menu = UIStackView()
        menu.axis = .vertical
        menu.spacing = 2
        menu.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(highlight)
        left.addSubview(menu)
        let items: [(String, String, String)] = [("ИГРАТЬ", "PLAY", "play.fill"), ("НАСТРОЙКИ", "SETTINGS", "gearshape.fill"),
                                                 ("УПРАВЛЕНИЕ", "CONTROLS", "gamecontroller.fill"), ("ГРАФИКА", "GRAPHICS", "display"),
                                                 ("ОБ ИГРЕ", "ABOUT", "info.circle")]
        for (i, it) in items.enumerated() {
            let r = MenuRow(icon: it.2, big: i == 0)
            bind { [unowned self, unowned r] in r.title = t(it.0, it.1) }
            r.addAction(UIAction { [weak self] _ in self?.tapRow(i) }, for: .touchUpInside)
            rows.append(r)
            menu.addArrangedSubview(r)
            r.heightAnchor.constraint(equalToConstant: i == 0 ? 50 : 40).isActive = true
        }
        rows[0].isOn = true
        NSLayoutConstraint.activate([
            logo.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 4),
            logo.topAnchor.constraint(equalTo: left.topAnchor, constant: 8),
            subtitle.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 4),
            subtitle.topAnchor.constraint(equalTo: logo.bottomAnchor, constant: 4),
            menu.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            menu.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            menu.topAnchor.constraint(greaterThanOrEqualTo: subtitle.bottomAnchor, constant: 14),
            menu.bottomAnchor.constraint(equalTo: left.bottomAnchor),
        ])
    }

    private func highlightFrame(_ i: Int) -> CGRect {
        let r = rows[i]
        return r.convert(r.bounds, to: left)
    }

    private func tapRow(_ i: Int) {
        haptic.selectionChanged()
        if i == 0 {
            moveHighlight(to: 0)
            closePanel()
            start()
            return
        }
        if panelOpen && shownPage == i - 1 {  // the same section again: back to the city
            moveHighlight(to: 0)
            closePanel()
            return
        }
        moveHighlight(to: i)
        openPanel(page: i - 1)
    }

    private func moveHighlight(to i: Int) {
        selected = i
        for (k, r) in rows.enumerated() { r.isOn = k == i }
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
            self.highlight.frame = self.highlightFrame(i)
        }
        highlight.pulse()
    }

    // ---- the panel on the right ----
    private func buildPanel() {
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.layer.cornerRadius = 22
        panel.layer.cornerCurve = .continuous
        panel.clipsToBounds = true
        panel.layer.borderWidth = 0.6
        panel.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        view.addSubview(panel)
        let tint = UIView()
        tint.backgroundColor = UIColor(red: 0.06, green: 0.04, blue: 0.035, alpha: 0.55)
        tint.frame = panel.bounds
        tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        panel.contentView.addSubview(tint)
        let bar = UIView()
        bar.backgroundColor = Self.red
        bar.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView.addSubview(bar)
        panelTitle.font = Self.condensed(22, .bold)
        panelTitle.textColor = Self.ink
        panelTitle.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView.addSubview(panelTitle)
        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)), for: .normal)
        close.tintColor = Self.dim
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addAction(UIAction { [weak self] _ in self?.moveHighlight(to: 0); self?.closePanel() }, for: .touchUpInside)
        panel.contentView.addSubview(close)
        panelBody.translatesAutoresizingMaskIntoConstraints = false
        panelBody.clipsToBounds = true
        panel.contentView.addSubview(panelBody)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 18),
            bar.centerYAnchor.constraint(equalTo: panelTitle.centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 4), bar.heightAnchor.constraint(equalToConstant: 22),
            panelTitle.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 10),
            panelTitle.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 14),
            close.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -10),
            close.centerYAnchor.constraint(equalTo: panelTitle.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 36), close.heightAnchor.constraint(equalToConstant: 36),
            panelBody.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor),
            panelBody.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor),
            panelBody.topAnchor.constraint(equalTo: panelTitle.bottomAnchor, constant: 8),
            panelBody.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor),
        ])

        // settings: screen, frames, language, start
        let set = page()
        chips(set, ("Язык игры", "Game language"), key: "gameLanguage", [("Русский", "Русский"), ("English", "English")],
              icons: ["textformat", "textformat.abc"], def: 0) { [weak self] in self?.languageChanged() }
        chips(set, ("Кадр", "Frame"), key: "screenMode", [("Широкий", "Wide"), ("16:9 с полями", "16:9 bars"), ("Растянуть", "Stretch")], def: 0)
        chips(set, ("Кадры в секунду", "Frame rate"), key: "fpsLimit5", [("Авто", "Auto"), ("30", "30"), ("40", "40"), ("60", "60"), ("∞", "∞")], def: 0)
        toggle(set, ("Ровный темп", "Steady pace"), sub: ("60 / 40 / 30 по нагрузке и нагреву", "60 / 40 / 30 by load and heat"), key: "fpsStable", def: true)
        toggle(set, ("Снижать кадры при нагреве", "Lower the rate when hot"), sub: ("Телефон дольше остаётся холодным", "Keeps the phone cooler for longer"), key: "thermalCap", def: true)
        toggle(set, ("Счётчик кадров", "Frame counter"), sub: ("FPS, нагрузка и температура сверху слева", "FPS, load and heat at the top left"), key: "stats", def: true)
        toggle(set, ("Пропускать заставки", "Skip intro logos"), sub: ("Логотипы NVIDIA и 2K при старте", "NVIDIA and 2K logos at start"), key: "skipLogos", def: true)

        let ctl = page()
        chips(ctl, ("В машине", "In the car"), key: "carControl", [("Джойстик", "Stick"), ("Кнопки", "Buttons")], icons: ["circle.circle", "square.grid.2x2.fill"], def: 0)
        chips(ctl, ("Мини-карта", "Minimap"), key: "radarCorner", [("Справа внизу", "Bottom right"), ("Слева вверху", "Top left")], def: 1)
        toggle(ctl, ("Контекстные кнопки", "Context buttons"), sub: ("«Действие» и «Сесть» только когда доступны", "“Action” and “Enter” only when available"), key: "contextActions", def: true)
        toggle(ctl, ("Подписи под кнопками", "Button labels"), sub: nil, key: "labels", def: true)
        slider(ctl, ("Размер кнопок", "Button size"), key: "btnScale", min: 0.8, max: 1.4, def: 1.0, format: "×%.2f")
        slider(ctl, ("Чувствительность камеры", "Camera sensitivity"), key: "camGain", min: 0.4, max: 2.5, def: 1.0, format: "×%.1f")
        slider(ctl, ("Яркость кнопок", "Button opacity"), key: "opacity", min: 0.25, max: 1.0, def: 0.6, format: "%.0f%%", scale: 100)
        toggle(ctl, ("Инверсия камеры", "Invert camera"), sub: ("По вертикали", "Vertical"), key: "invertY", def: false)
        toggle(ctl, ("Бег у края стика", "Run at the stick's edge"), sub: ("Отклоните стик до упора, чтобы бежать", "Push the stick all the way to run"), key: "autoRun", def: true)

        let gfx = page()
        chips(gfx, ("Пресет", "Preset"), key: "preset", [("Быстро", "Fast"), ("Баланс", "Balanced"), ("Красиво", "Beautiful")],
              icons: ["hare.fill", "scalemass.fill", "sparkles"], def: 0) { [weak self] in self?.updateHints(animated: true); self?.refreshPill() }
        hintLabel(gfx, presetHint)
        chips(gfx, ("Разрешение", "Resolution"), key: "resolution", [("540p", "540p"), ("720p", "720p"), ("1080p", "1080p")], def: 0) { [weak self] in self?.updateHints(animated: true) }
        hintLabel(gfx, resHint)
        toggle(gfx, ("Быстрые тени", "Fast shadows"), sub: ("Меньше нагрузка на видеокарту, края теней грубее", "Less GPU load, rougher shadow edges"), key: "fastShadows", def: false)

        let about = page()
        let text = UILabel()
        text.numberOfLines = 0
        text.font = .systemFont(ofSize: 13)
        text.textColor = Self.ink
        bind { [unowned self] in
            text.text = t("Mafia II, перенесённая на iPhone: оригинальный код игры перекомпилирован из вашей копии GOG, графика идёт через DXVK, MoltenVK и Metal.\n\nНужна ваша собственная копия игры. Файлы игры в приложение не входят.",
                          "Mafia II brought to the iPhone: the game's original code recompiled from your GOG copy, graphics through DXVK, MoltenVK and Metal.\n\nYour own copy of the game is needed. No game files come with the app.")
        }
        stackOf(about).addArrangedSubview(text)
        let credit = UILabel()
        credit.text = "Mafia II Android port by VinTeRuS"
        credit.font = .systemFont(ofSize: 12, weight: .semibold)
        credit.textColor = Self.gold
        stackOf(about).addArrangedSubview(credit)
        for p in pages { p.isHidden = true }
    }

    private func openPanel(page i: Int) {
        let titles = [("Настройки", "Settings"), ("Управление", "Controls"), ("Графика", "Graphics"), ("Об игре", "About")]
        panelTitle.text = t(titles[i].0, titles[i].1)
        let old = shownPage >= 0 ? pages[shownPage] : nil
        shownPage = i
        let new = pages[i]
        new.isHidden = false
        new.contentOffset = .zero
        if let old, old !== new {
            new.alpha = 0
            new.transform = CGAffineTransform(translationX: 0, y: 18)
            UIView.animate(withDuration: 0.35) { old.alpha = 0 } completion: { _ in if old !== self.pages[self.shownPage] { old.isHidden = true }; old.alpha = 1 }
            UIView.animate(withDuration: 0.45, delay: 0.08, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2, options: []) {
                new.alpha = 1
                new.transform = .identity
            }
        }
        staggerRows(of: new, delay: 0.08)
        if !panelOpen {
            panelOpen = true
            panel.transform = CGAffineTransform(translationX: 80, y: 0).scaledBy(x: 0.96, y: 0.96)
            UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.3, options: []) {
                self.panel.alpha = 1
                self.panel.transform = .identity
                self.tip.alpha = 0
                self.tip.transform = CGAffineTransform(translationX: 40, y: 0)
            }
            city.focus(true)
        }
    }

    private func closePanel() {
        guard panelOpen else { return }
        panelOpen = false
        UIView.animate(withDuration: 0.4, delay: 0, options: .curveEaseIn) {
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(translationX: 80, y: 0)
        } completion: { _ in
            for p in self.pages { p.isHidden = true }
            self.shownPage = -1
        }
        UIView.animate(withDuration: 0.5, delay: 0.2, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.3, options: []) {
            self.tip.alpha = 1
            self.tip.transform = .identity
        }
        city.focus(false)
    }

    // ---- quick buttons at the top right ----
    private var pillButtons: [UIButton] = []
    private func buildPill() {
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.layer.cornerRadius = 22
        pill.layer.cornerCurve = .continuous
        pill.clipsToBounds = true
        pill.layer.borderWidth = 0.6
        pill.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        view.addSubview(pill)
        let row = UIStackView()
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: pill.contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor),
        ])
        for (i, icon) in ["globe", "speedometer", "display"].enumerated() {
            var cfg = UIButton.Configuration.plain()
            cfg.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
            cfg.imagePadding = 8
            cfg.baseForegroundColor = Self.ink
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            let b = UIButton(configuration: cfg)
            b.addAction(UIAction { [weak self] _ in self?.tapPill(i) }, for: .touchUpInside)
            pillButtons.append(b)
            row.addArrangedSubview(b)
        }
        bind { [unowned self] in refreshPill() }
    }

    private func refreshPill() {
        let lang = en ? "English" : "Русский"
        let fps = [t("Авто", "Auto"), "30", "40", "60", "∞"][min(4, max(0, d.object(forKey: "fpsLimit5") as? Int ?? 0))]
        let preset = [t("Быстро", "Fast"), t("Баланс", "Balanced"), t("Красиво", "Beautiful")][min(2, max(0, d.object(forKey: "preset") as? Int ?? 0))]
        for (b, title) in zip(pillButtons, ["\(lang)  ›", "\(fps) \(t("к/с", "fps"))  ›", "\(preset)  ›"]) {
            var cfg = b.configuration
            cfg?.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]))
            b.configuration = cfg
        }
    }

    private func tapPill(_ i: Int) {
        haptic.selectionChanged()
        switch i {
        case 0:  // the language switches right here
            d.set(en ? 0 : 1, forKey: "gameLanguage")
            chipsByKey["gameLanguage"]?.setSelected(en ? 1 : 0)
            languageChanged()
        case 1: moveHighlight(to: 1); openPanel(page: 0)
        default: moveHighlight(to: 3); openPanel(page: 2)
        }
    }

    // ---- appearance ----
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        city.start()
        UIView.animate(withDuration: 1.6, delay: 0, options: .curveEaseOut) { self.city.alpha = 1 }
        for (i, l) in logo.arrangedSubviews.enumerated() {
            l.alpha = 0
            l.transform = CGAffineTransform(translationX: -40, y: 0)
            UIView.animate(withDuration: 0.9, delay: 0.4 + Double(i) * 0.18, usingSpringWithDamping: 0.75, initialSpringVelocity: 0.3, options: []) {
                l.alpha = 1
                l.transform = .identity
            }
        }
        subtitle.alpha = 0
        UIView.animate(withDuration: 0.8, delay: 0.9) { self.subtitle.alpha = 1 }
        for (i, r) in rows.enumerated() {
            r.alpha = 0
            r.transform = CGAffineTransform(translationX: -60, y: 0)
            UIView.animate(withDuration: 0.7, delay: 1.0 + Double(i) * 0.08, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.3, options: []) {
                r.alpha = 1
                r.transform = .identity
            }
        }
        highlight.alpha = 0
        UIView.animate(withDuration: 0.6, delay: 1.0) { self.highlight.alpha = 1 } completion: { _ in self.highlight.startIdle() }
        pill.alpha = 0
        pill.transform = CGAffineTransform(translationX: 0, y: -30)
        tip.alpha = 0
        tip.transform = CGAffineTransform(translationX: 60, y: 0)
        version.alpha = 0
        UIView.animate(withDuration: 0.8, delay: 1.3, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.3, options: []) {
            self.pill.alpha = 1
            self.pill.transform = .identity
            self.tip.alpha = 1
            self.tip.transform = .identity
            self.version.alpha = 1
        } completion: { _ in self.tip.startCycling() }
    }

    // ---- start: the exit animation, then the game ----
    private func start() {
        guard !leaving else { return }
        leaving = true
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        highlight.flash()
        city.flyIn()
        UIView.animate(withDuration: 0.6, delay: 0.15, options: .curveEaseIn) {
            self.left.transform = CGAffineTransform(translationX: -120, y: 0)
            self.left.alpha = 0
            self.pill.alpha = 0
            self.tip.alpha = 0
            self.version.alpha = 0
            self.panel.alpha = 0
        }
        let black = UIView(frame: view.bounds)
        black.backgroundColor = .black
        black.alpha = 0
        view.addSubview(black)
        UIView.animate(withDuration: 0.6, delay: 0.7, options: .curveEaseIn) { black.alpha = 1 } completion: { _ in
            self.city.stop()
            self.tip.stopCycling()
            self.done = true
        }
    }

    // ---- pages and rows ----
    private func page() -> UIScrollView {
        let sc = UIScrollView()
        sc.translatesAutoresizingMaskIntoConstraints = false
        sc.showsVerticalScrollIndicator = false
        sc.alwaysBounceVertical = true
        let st = UIStackView()
        st.axis = .vertical
        st.spacing = 14
        st.translatesAutoresizingMaskIntoConstraints = false
        sc.addSubview(st)
        panelBody.addSubview(sc)
        NSLayoutConstraint.activate([
            sc.leadingAnchor.constraint(equalTo: panelBody.leadingAnchor), sc.trailingAnchor.constraint(equalTo: panelBody.trailingAnchor),
            sc.topAnchor.constraint(equalTo: panelBody.topAnchor), sc.bottomAnchor.constraint(equalTo: panelBody.bottomAnchor),
            st.topAnchor.constraint(equalTo: sc.contentLayoutGuide.topAnchor, constant: 6),
            st.bottomAnchor.constraint(equalTo: sc.contentLayoutGuide.bottomAnchor, constant: -16),
            st.leadingAnchor.constraint(equalTo: sc.frameLayoutGuide.leadingAnchor, constant: 18),
            st.trailingAnchor.constraint(equalTo: sc.frameLayoutGuide.trailingAnchor, constant: -18),
        ])
        pages.append(sc)
        return sc
    }

    private func stackOf(_ p: UIScrollView) -> UIStackView { p.subviews.compactMap { $0 as? UIStackView }.first! }

    private func caption(_ text: (String, String)) -> UILabel {
        let l = UILabel()
        bind { [unowned self, unowned l] in
            l.attributedText = NSAttributedString(string: t(text.0, text.1).uppercased(), attributes: [
                .kern: 1.6, .font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Self.gold])
        }
        return l
    }

    private func chips(_ p: UIScrollView, _ text: (String, String), key: String, _ items: [(String, String)], icons: [String]? = nil, def: Int,
                       changed: (() -> Void)? = nil) {
        let col = UIStackView()
        col.axis = .vertical
        col.spacing = 7
        col.addArrangedSubview(caption(text))
        let sel = min(items.count - 1, max(0, d.object(forKey: key) as? Int ?? def))
        let c = ChipGroup(items: items.map { $0.0 }, icons: icons, selected: sel)
        chipsByKey[key] = c
        bind { [unowned self, unowned c] in c.setTitles(items.map { t($0.0, $0.1) }) }
        c.onChange = { [weak self] i in
            self?.haptic.selectionChanged()
            self?.d.set(i, forKey: key)
            self?.refreshPill()
            changed?()
        }
        col.addArrangedSubview(c)
        stackOf(p).addArrangedSubview(col)
    }

    private func hintLabel(_ p: UIScrollView, _ l: UILabel) {
        l.font = .systemFont(ofSize: 12)
        l.textColor = Self.dim
        l.numberOfLines = 0
        stackOf(p).addArrangedSubview(l)
        stackOf(p).setCustomSpacing(18, after: l)
    }

    private func toggle(_ p: UIScrollView, _ text: (String, String), sub: (String, String)?, key: String, def: Bool) {
        let c = UISwitch()
        c.isOn = d.object(forKey: key) as? Bool ?? def
        c.onTintColor = Self.red
        c.addAction(UIAction { [weak self] _ in
            self?.haptic.selectionChanged()
            self?.d.set(c.isOn, forKey: key)
        }, for: .valueChanged)
        let tl = UILabel()
        tl.font = .systemFont(ofSize: 15, weight: .semibold)
        tl.textColor = Self.ink
        bind { [unowned self, unowned tl] in tl.text = t(text.0, text.1) }
        let texts = UIStackView(arrangedSubviews: [tl])
        texts.axis = .vertical
        texts.spacing = 2
        if let sub {
            let s = UILabel()
            s.font = .systemFont(ofSize: 11.5)
            s.textColor = Self.dim
            s.numberOfLines = 0
            bind { [unowned self, unowned s] in s.text = t(sub.0, sub.1) }
            texts.addArrangedSubview(s)
        }
        let r = UIStackView(arrangedSubviews: [texts, c])
        r.alignment = .center
        r.spacing = 12
        stackOf(p).addArrangedSubview(r)
    }

    private func slider(_ p: UIScrollView, _ text: (String, String), key: String, min: Float, max: Float, def: Float,
                        format: String, scale: Float = 1) {
        let c = UISlider()
        c.minimumValue = min
        c.maximumValue = max
        c.value = Float(d.object(forKey: key) as? Double ?? Double(def))
        c.minimumTrackTintColor = Self.red
        c.maximumTrackTintColor = UIColor(white: 1, alpha: 0.15)
        let value = UILabel()
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        value.textColor = Self.ink
        value.text = String(format: format, c.value * scale)
        c.addAction(UIAction { [weak self] _ in
            self?.d.set(Double(c.value), forKey: key)
            value.text = String(format: format, c.value * scale)
        }, for: .valueChanged)
        let head = UIStackView(arrangedSubviews: [caption(text), UIView(), value])
        let col = UIStackView(arrangedSubviews: [head, c])
        col.axis = .vertical
        col.spacing = 4
        stackOf(p).addArrangedSubview(col)
    }

    private func updateHints(animated: Bool) {
        let p = min(2, max(0, d.object(forKey: "preset") as? Int ?? 0))
        let r = min(2, max(0, d.object(forKey: "resolution") as? Int ?? 0))
        let set = { [unowned self] in
            presetHint.text = t(Self.presetHints[p].0, Self.presetHints[p].1)
            resHint.text = t(Self.resHints[r].0, Self.resHints[r].1)
        }
        guard animated else { set(); return }
        UIView.transition(with: panelBody, duration: 0.25, options: .transitionCrossDissolve, animations: set)
    }

    private func staggerRows(of p: UIScrollView, delay: Double) {
        for (k, r) in stackOf(p).arrangedSubviews.enumerated() {
            r.alpha = 0
            r.transform = CGAffineTransform(translationX: 24, y: 0)
            UIView.animate(withDuration: 0.5, delay: delay + Double(k) * 0.04, usingSpringWithDamping: 0.85,
                           initialSpringVelocity: 0.2, options: [.allowUserInteraction]) {
                r.alpha = 1
                r.transform = .identity
            }
        }
    }

    static func condensed(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight, width: .condensed)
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
        setenv("MAFIA2RE_LOAD_GOVERNOR", "0", 1)  // lowered traffic/LOD/cloth without raising the frame rate (1.2 log)
        setenv("MAFIA2RE_SKIP_LOGOS", (d.object(forKey: "skipLogos") as? Bool ?? true) ? "1" : "0", 1)
        setenv("MAFIA2RE_FPS_STABLE", (d.object(forKey: "fpsStable") as? Bool ?? true) ? "1" : "0", 1)
        setenv("MAFIA2RE_RADAR_CORNER", (d.object(forKey: "radarCorner") as? Int ?? 1) == 1 ? "1" : "0", 1)
        setenv("MAFIA2RE_STATS", (d.object(forKey: "stats") as? Bool ?? true) ? "1" : "0", 1)
        return Int32(d.object(forKey: "gameLanguage") as? Int ?? 0)
    }
}

/// A menu line: icon and title; the chosen one is brighter (the red bar behind it is MenuHighlight).
final class MenuRow: UIControl {
    private let icon = UIImageView()
    private let label = UILabel()
    private let big: Bool
    var title: String = "" { didSet { label.text = title } }
    var isOn = false {
        didSet {
            UIView.animate(withDuration: 0.3) {
                self.label.textColor = self.isOn ? .white : LauncherController.ink.withAlphaComponent(0.72)
                self.icon.tintColor = self.isOn ? .white : LauncherController.ink.withAlphaComponent(0.72)
                self.label.transform = self.isOn ? CGAffineTransform(translationX: 6, y: 0) : .identity
            }
        }
    }

    init(icon name: String, big: Bool) {
        self.big = big
        super.init(frame: .zero)
        icon.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: big ? 20 : 17, weight: .semibold))
        icon.contentMode = .center
        icon.tintColor = LauncherController.ink.withAlphaComponent(0.72)
        label.font = LauncherController.condensed(big ? 26 : 20, big ? .bold : .medium)
        label.textColor = LauncherController.ink.withAlphaComponent(0.72)
        for v in [icon, label] { v.translatesAutoresizingMaskIntoConstraints = false; v.isUserInteractionEnabled = false; addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0.5, options: [.allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
    }
}

/// The red bar behind the chosen menu line: a gradient that fades to the right, a glow, a light sweep.
final class MenuHighlight: UIView {
    private let fill = CAGradientLayer()
    private let edge = CALayer()
    private let shine = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        fill.colors = [UIColor(red: 0.85, green: 0.12, blue: 0.10, alpha: 0.95).cgColor,
                       UIColor(red: 0.65, green: 0.06, blue: 0.05, alpha: 0.75).cgColor,
                       UIColor(red: 0.5, green: 0.04, blue: 0.04, alpha: 0).cgColor]
        fill.locations = [0, 0.55, 1]
        fill.startPoint = CGPoint(x: 0, y: 0.5)
        fill.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(fill)
        edge.backgroundColor = UIColor(red: 1, green: 0.3, blue: 0.25, alpha: 1).cgColor
        layer.addSublayer(edge)
        shine.colors = [UIColor(white: 1, alpha: 0).cgColor, UIColor(white: 1, alpha: 0.22).cgColor, UIColor(white: 1, alpha: 0).cgColor]
        shine.startPoint = CGPoint(x: 0, y: 0.5)
        shine.endPoint = CGPoint(x: 1, y: 0.5)
        fill.addSublayer(shine)
        fill.masksToBounds = true
        layer.shadowColor = UIColor(red: 1, green: 0.1, blue: 0.05, alpha: 1).cgColor
        layer.shadowOpacity = 0.55
        layer.shadowRadius = 14
        layer.shadowOffset = .zero
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        fill.cornerRadius = 4
        edge.frame = CGRect(x: 0, y: 0, width: 3, height: bounds.height)
        shine.frame = CGRect(x: -bounds.width * 0.5, y: 0, width: bounds.width * 0.5, height: bounds.height)
        layer.shadowPath = UIBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), cornerRadius: 4).cgPath
        CATransaction.commit()
    }

    func startIdle() {
        let sweep = CABasicAnimation(keyPath: "transform.translation.x")
        sweep.fromValue = 0
        sweep.toValue = bounds.width * 1.6
        sweep.duration = 1.6
        let g = CAAnimationGroup()
        g.animations = [sweep]
        g.duration = 4.0
        g.repeatCount = .infinity
        shine.add(g, forKey: "sweep")
        let glow = CABasicAnimation(keyPath: "shadowOpacity")
        glow.fromValue = 0.35
        glow.toValue = 0.8
        glow.duration = 1.8
        glow.autoreverses = true
        glow.repeatCount = .infinity
        layer.add(glow, forKey: "glow")
    }

    func pulse() {
        let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
        a.values = [1, 1.12, 1]
        a.duration = 0.35
        layer.add(a, forKey: "pulse")
    }

    func flash() {
        let a = CABasicAnimation(keyPath: "shadowRadius")
        a.toValue = 40
        a.duration = 0.4
        a.autoreverses = true
        layer.add(a, forKey: "flash")
    }
}

/// Bottom right: tips that change every few seconds, each with an icon tile.
final class TipCard: UIVisualEffectView {
    var tips: [(String, String, String)] = [] { didSet { show(index % max(1, tips.count), animated: false) } }
    private var index = 0
    private var timer: Timer?
    private let tile = UIView()
    private let glyph = UIImageView()
    private let title = UILabel()
    private let body = UILabel()
    private let accent = UIView()
    private let dots = UIStackView()

    init() {
        super.init(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        clipsToBounds = true
        layer.borderWidth = 0.6
        layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        accent.backgroundColor = LauncherController.red
        tile.backgroundColor = UIColor(red: 0.25, green: 0.12, blue: 0.08, alpha: 0.9)
        tile.layer.cornerRadius = 10
        glyph.tintColor = LauncherController.gold
        glyph.contentMode = .center
        title.font = LauncherController.condensed(17, .semibold)
        title.textColor = LauncherController.ink
        body.font = .systemFont(ofSize: 12)
        body.textColor = LauncherController.dim
        body.numberOfLines = 2
        dots.spacing = 4
        for v in [accent, tile, glyph, title, body, dots] { v.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(v) }
        NSLayoutConstraint.activate([
            accent.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), accent.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            accent.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12), accent.widthAnchor.constraint(equalToConstant: 3),
            tile.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12), tile.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: 60), tile.heightAnchor.constraint(equalToConstant: 60),
            glyph.centerXAnchor.constraint(equalTo: tile.centerXAnchor), glyph.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 12), title.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12),
            body.leadingAnchor.constraint(equalTo: title.leadingAnchor), body.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            body.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            dots.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12), dots.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ i: Int, animated: Bool) {
        guard !tips.isEmpty else { return }
        index = i
        let apply = {
            self.title.text = self.tips[i].0
            self.body.text = self.tips[i].1
            self.glyph.image = UIImage(systemName: self.tips[i].2, withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
            if self.dots.arrangedSubviews.count != self.tips.count {
                self.dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for _ in self.tips { let d = UIView(); d.layer.cornerRadius = 2; d.widthAnchor.constraint(equalToConstant: 4).isActive = true; d.heightAnchor.constraint(equalToConstant: 4).isActive = true; self.dots.addArrangedSubview(d) }
            }
            for (k, d) in self.dots.arrangedSubviews.enumerated() { d.backgroundColor = k == i ? LauncherController.red : UIColor(white: 1, alpha: 0.25) }
        }
        guard animated else { apply(); return }
        UIView.animate(withDuration: 0.25, animations: {
            for v in [self.title, self.body, self.glyph] { v.alpha = 0; v.transform = CGAffineTransform(translationX: -14, y: 0) }
        }) { _ in
            apply()
            for v in [self.title, self.body, self.glyph] { v.transform = CGAffineTransform(translationX: 14, y: 0) }
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.3, options: []) {
                for v in [self.title, self.body, self.glyph] { v.alpha = 1; v.transform = .identity }
            }
        }
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [1, 1.12, 1]
        a.duration = 0.5
        tile.layer.add(a, forKey: "pop")
    }

    func startCycling() {
        timer?.invalidate()
        // the launcher turns the run loop itself (m2_ios_choose_language): a common-mode timer fires there
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, !self.tips.isEmpty else { return }
            self.show((self.index + 1) % self.tips.count, animated: true)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopCycling() { timer?.invalidate(); timer = nil }
}

/// Choices in a row; a red pill slides under the chosen one.
final class ChipGroup: UIView {
    var onChange: ((Int) -> Void)?
    private var buttons: [UIButton] = []
    private let pill = UIView()
    private let row = UIStackView()
    private(set) var selected: Int

    init(items: [String], icons: [String]?, selected: Int) {
        self.selected = selected
        super.init(frame: .zero)
        backgroundColor = UIColor(white: 1, alpha: 0.07)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        pill.backgroundColor = LauncherController.red
        pill.layer.cornerRadius = 11
        pill.layer.cornerCurve = .continuous
        pill.layer.shadowColor = LauncherController.red.cgColor
        pill.layer.shadowOpacity = 0.7
        pill.layer.shadowRadius = 10
        pill.layer.shadowOffset = .zero
        addSubview(pill)
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        for (i, t) in items.enumerated() {
            var cfg = UIButton.Configuration.plain()
            cfg.title = t
            if let icons { cfg.image = UIImage(systemName: icons[i], withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)) }
            cfg.imagePadding = 6
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a
                a.font = .systemFont(ofSize: 14, weight: .semibold)
                return a
            }
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 6, bottom: 9, trailing: 6)
            let b = UIButton(configuration: cfg)
            b.tintColor = i == selected ? .white : LauncherController.dim
            b.configurationUpdateHandler = { b in
                b.titleLabel?.numberOfLines = 1
                b.titleLabel?.adjustsFontSizeToFitWidth = true
                b.titleLabel?.minimumScaleFactor = 0.7
            }
            b.addAction(UIAction { [weak self] _ in self?.select(i) }, for: .touchUpInside)
            buttons.append(b)
            row.addArrangedSubview(b)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            heightAnchor.constraint(equalToConstant: 44),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        row.layoutIfNeeded()
        if pill.layer.animationKeys() == nil { pill.frame = frameFor(selected) }
    }

    func setTitles(_ t: [String]) {
        for (b, title) in zip(buttons, t) { b.configuration?.title = title }
    }

    func setSelected(_ i: Int) {
        guard i != selected, i >= 0, i < buttons.count else { return }
        selected = i
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.5, options: []) {
            self.pill.frame = self.frameFor(i)
            for (k, b) in self.buttons.enumerated() { b.tintColor = k == i ? .white : LauncherController.dim }
        }
    }

    private func frameFor(_ i: Int) -> CGRect { buttons[i].convert(buttons[i].bounds, to: self).insetBy(dx: 1, dy: 1) }

    private func select(_ i: Int) {
        guard i != selected else { return }
        selected = i
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.5, options: [.allowUserInteraction]) {
            self.pill.frame = self.frameFor(i)
            for (k, b) in self.buttons.enumerated() { b.tintColor = k == i ? .white : LauncherController.dim }
        }
        let b = buttons[i]
        b.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 0.8, options: []) { b.transform = .identity }
        onChange?(i)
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
