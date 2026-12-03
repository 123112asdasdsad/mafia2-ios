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
///
/// Look: a night city of the 1940s drawn in code (no game art in the app): a skyline with lit windows, falling snow,
/// drifting fog and a vignette; the title types itself in, the settings sit on a glass card with tabs, and the
/// selection pills slide between choices. "Играть" plays an exit animation before the game starts.
final class LauncherController: UIViewController {
    var done = false
    private let d = UserDefaults.standard
    private var leaving = false

    static let red = UIColor(red: 0.78, green: 0.13, blue: 0.11, alpha: 1)
    static let ink = UIColor(red: 0.95, green: 0.91, blue: 0.83, alpha: 1)
    static let dim = UIColor(red: 0.95, green: 0.91, blue: 0.83, alpha: 0.55)
    static let gold = UIColor(red: 0.93, green: 0.74, blue: 0.42, alpha: 1)

    private static let presetHints = [
        "Быстро: дальность прорисовки ниже, простые тени, меньше машин. Ровные 60 кадров.",
        "Баланс: средние тени и дальность прорисовки, больше машин и прохожих.",
        "Красиво: всё как на ПК на максимуме. В городе кадров будет меньше.",
    ]
    private static let resHints = [
        "540p: ровные 60 кадров в городе. Картинка увеличивается до экрана с повышением резкости.",
        "720p: чётче, нагрузка на видеокарту в 1,8 раза выше, телефон греется сильнее.",
        "1080p: 60 кадров, пока телефон холодный; прогревшись, держит 30–40. В режиме «Авто» темп сразу 40.",
    ]

    private let backdrop = LauncherBackdrop()
    private let titleBox = UIStackView()
    private let tagline = UILabel()
    private let version = UILabel()
    private let play = PlayButton()
    private let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let tabs = TabStrip(items: [("Графика", "sparkles"), ("Экран", "rectangle.expand.vertical"),
                                       ("Кнопки", "gamecontroller.fill"), ("Игра", "globe")])
    private let pages = UIView()
    private var pageViews: [UIScrollView] = []
    private var current = 0
    private let presetHint = UILabel()
    private let resHint = UILabel()
    private let haptic = UISelectionFeedbackGenerator()

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)

        // ---- left: title, tagline, play ----
        let left = UIView()
        left.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(left)
        titleBox.axis = .horizontal
        titleBox.spacing = 1
        titleBox.translatesAutoresizingMaskIntoConstraints = false
        let titleFont = UIFont(name: "Didot-Bold", size: 58) ?? UIFont(name: "Georgia-Bold", size: 54) ?? .systemFont(ofSize: 54, weight: .black)
        for ch in "MAFIA II" {
            let l = UILabel()
            l.text = String(ch)
            l.font = titleFont
            l.textColor = Self.ink
            l.layer.shadowColor = UIColor.black.cgColor
            l.layer.shadowOpacity = 0.8
            l.layer.shadowRadius = 10
            l.layer.shadowOffset = .zero
            l.alpha = 0
            titleBox.addArrangedSubview(l)
        }
        left.addSubview(titleBox)
        let rule = UIView()
        rule.backgroundColor = Self.red
        rule.translatesAutoresizingMaskIntoConstraints = false
        rule.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        left.addSubview(rule)
        tagline.attributedText = NSAttributedString(string: "EMPIRE BAY  ·  1945", attributes: [
            .kern: 4.0, .font: UIFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Self.gold])
        tagline.alpha = 0
        tagline.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(tagline)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        version.text = "iPhone · версия \(v)"
        version.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        version.textColor = Self.dim
        version.alpha = 0
        version.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(version)
        play.translatesAutoresizingMaskIntoConstraints = false
        play.alpha = 0
        play.addAction(UIAction { [weak self] _ in self?.start() }, for: .touchUpInside)
        left.addSubview(play)

        // ---- right: the glass card with tabs ----
        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 24
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.layer.borderWidth = 0.6
        card.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        view.addSubview(card)
        let tint = UIView()
        tint.backgroundColor = UIColor(red: 0.08, green: 0.05, blue: 0.04, alpha: 0.45)
        tint.frame = card.bounds
        tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        card.contentView.addSubview(tint)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabs.onSelect = { [weak self] i in self?.showPage(i) }
        card.contentView.addSubview(tabs)
        pages.translatesAutoresizingMaskIntoConstraints = false
        pages.clipsToBounds = true
        card.contentView.addSubview(pages)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 20),
            left.topAnchor.constraint(equalTo: g.topAnchor, constant: 12),
            left.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -14),
            left.widthAnchor.constraint(equalTo: g.widthAnchor, multiplier: 0.36),
            titleBox.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            titleBox.topAnchor.constraint(equalTo: left.topAnchor, constant: 18),
            rule.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 2),
            rule.topAnchor.constraint(equalTo: titleBox.bottomAnchor, constant: 2),
            rule.heightAnchor.constraint(equalToConstant: 3),
            rule.widthAnchor.constraint(equalToConstant: 120),
            tagline.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 2),
            tagline.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 12),
            play.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            play.bottomAnchor.constraint(equalTo: version.topAnchor, constant: -14),
            play.widthAnchor.constraint(equalToConstant: 230),
            play.heightAnchor.constraint(equalToConstant: 60),
            version.leadingAnchor.constraint(equalTo: left.leadingAnchor, constant: 4),
            version.bottomAnchor.constraint(equalTo: left.bottomAnchor),

            card.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 18),
            card.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -14),
            card.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            card.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10),
            tabs.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 10),
            tabs.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -10),
            tabs.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 10),
            tabs.heightAnchor.constraint(equalToConstant: 54),
            pages.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor),
            pages.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor),
            pages.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 6),
            pages.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor),
        ])
        self.rule = rule

        // ---- the pages ----
        let gfx = page()
        chips(gfx, "Пресет", key: "preset", ["Быстро", "Баланс", "Красиво"], icons: ["hare.fill", "scalemass.fill", "sparkles"], def: 0) { [weak self] in self?.updateHints(animated: true) }
        hintLabel(gfx, presetHint)
        chips(gfx, "Разрешение", key: "resolution", ["540p", "720p", "1080p"], def: 0) { [weak self] in self?.updateHints(animated: true) }
        hintLabel(gfx, resHint)
        toggle(gfx, "Быстрые тени", sub: "Меньше нагрузка на видеокарту, края теней грубее", key: "fastShadows", def: false)
        toggle(gfx, "Убавлять трафик и дальность", sub: "При нехватке кадров. Почти не помогает", key: "loadGovernor2", def: false)

        let scr = page()
        chips(scr, "Кадр", key: "screenMode", ["Широкий", "16:9 с полями", "Растянуть"], def: 0)
        chips(scr, "Кадры в секунду", key: "fpsLimit5", ["Авто", "30", "40", "60", "∞"], def: 0)
        toggle(scr, "Ровный темп", sub: "60 / 40 / 30 по нагрузке и нагреву", key: "fpsStable", def: true)
        toggle(scr, "Снижать кадры при нагреве", sub: "Телефон дольше остаётся холодным", key: "thermalCap", def: true)
        toggle(scr, "Счётчик кадров", sub: "FPS, нагрузка и температура сверху слева", key: "stats", def: true)

        let ctl = page()
        chips(ctl, "В машине", key: "carControl", ["Джойстик", "Кнопки"], icons: ["circle.circle", "square.grid.2x2.fill"], def: 0)
        chips(ctl, "Мини-карта", key: "radarCorner", ["Справа внизу", "Слева вверху"], def: 1)
        toggle(ctl, "Контекстные кнопки", sub: "«Действие» и «Сесть» только когда доступны", key: "contextActions", def: true)
        toggle(ctl, "Подписи под кнопками", sub: nil, key: "labels", def: true)
        slider(ctl, "Размер кнопок", key: "btnScale", min: 0.8, max: 1.4, def: 1.0, format: "×%.2f")
        slider(ctl, "Чувствительность камеры", key: "camGain", min: 0.4, max: 2.5, def: 1.0, format: "×%.1f")
        slider(ctl, "Яркость кнопок", key: "opacity", min: 0.25, max: 1.0, def: 0.6, format: "%.0f%%", scale: 100)
        toggle(ctl, "Инверсия камеры", sub: "По вертикали", key: "invertY", def: false)
        toggle(ctl, "Бег у края стика", sub: "Отклоните стик до упора, чтобы бежать", key: "autoRun", def: true)

        let game = page()
        chips(game, "Язык", key: "gameLanguage", ["Русский", "English"], icons: ["textformat", "textformat.abc"], def: 0)
        toggle(game, "Пропускать заставки", sub: "Логотипы NVIDIA и 2K при старте", key: "skipLogos", def: true)
        let credit = UILabel()
        credit.text = "Mafia II Android port by VinTeRuS\nНужна ваша копия игры из GOG."
        credit.numberOfLines = 0
        credit.font = .systemFont(ofSize: 11)
        credit.textColor = Self.dim
        stackOf(game).addArrangedSubview(credit)

        updateHints(animated: false)
        for (i, p) in pageViews.enumerated() { p.isHidden = i != 0 }
    }

    private weak var rule: UIView?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        backdrop.startAnimating()
        // entry: letters fall in one by one, the rule draws, the card swings in, the button rises
        for (i, l) in titleBox.arrangedSubviews.enumerated() {
            l.transform = CGAffineTransform(translationX: 0, y: -24).scaledBy(x: 1.3, y: 1.3)
            UIView.animate(withDuration: 0.7, delay: 0.15 + Double(i) * 0.07, usingSpringWithDamping: 0.6,
                           initialSpringVelocity: 0.4, options: []) { l.alpha = 1; l.transform = .identity }
        }
        rule?.transform = CGAffineTransform(scaleX: 0.001, y: 1)
        UIView.animate(withDuration: 0.8, delay: 0.8, options: .curveEaseInOut) { self.rule?.transform = .identity }
        UIView.animate(withDuration: 0.8, delay: 1.0) { self.tagline.alpha = 1; self.version.alpha = 1 }
        play.transform = CGAffineTransform(translationX: 0, y: 30)
        UIView.animate(withDuration: 0.8, delay: 1.1, usingSpringWithDamping: 0.7, initialSpringVelocity: 0.3, options: []) {
            self.play.alpha = 1
            self.play.transform = .identity
        } completion: { _ in self.play.startIdle() }
        card.transform = CGAffineTransform(translationX: 120, y: 0).rotated(by: 0.04)
        card.alpha = 0
        UIView.animate(withDuration: 0.9, delay: 0.35, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.2, options: []) {
            self.card.transform = .identity
            self.card.alpha = 1
        }
        staggerRows(of: pageViews[current], delay: 0.6)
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
        pages.addSubview(sc)
        NSLayoutConstraint.activate([
            sc.leadingAnchor.constraint(equalTo: pages.leadingAnchor), sc.trailingAnchor.constraint(equalTo: pages.trailingAnchor),
            sc.topAnchor.constraint(equalTo: pages.topAnchor), sc.bottomAnchor.constraint(equalTo: pages.bottomAnchor),
            st.topAnchor.constraint(equalTo: sc.contentLayoutGuide.topAnchor, constant: 8),
            st.bottomAnchor.constraint(equalTo: sc.contentLayoutGuide.bottomAnchor, constant: -16),
            st.leadingAnchor.constraint(equalTo: sc.frameLayoutGuide.leadingAnchor, constant: 18),
            st.trailingAnchor.constraint(equalTo: sc.frameLayoutGuide.trailingAnchor, constant: -18),
        ])
        pageViews.append(sc)
        return sc
    }

    private func stackOf(_ p: UIScrollView) -> UIStackView { p.subviews.compactMap { $0 as? UIStackView }.first! }

    private func caption(_ text: String) -> UILabel {
        let l = UILabel()
        l.attributedText = NSAttributedString(string: text.uppercased(), attributes: [
            .kern: 1.6, .font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: Self.gold])
        return l
    }

    private func chips(_ p: UIScrollView, _ text: String, key: String, _ items: [String], icons: [String]? = nil, def: Int,
                       changed: (() -> Void)? = nil) {
        let col = UIStackView()
        col.axis = .vertical
        col.spacing = 7
        col.addArrangedSubview(caption(text))
        let sel = min(items.count - 1, max(0, d.object(forKey: key) as? Int ?? def))
        let c = ChipGroup(items: items, icons: icons, selected: sel)
        c.onChange = { [weak self] i in
            self?.haptic.selectionChanged()
            self?.d.set(i, forKey: key)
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

    private func toggle(_ p: UIScrollView, _ text: String, sub: String?, key: String, def: Bool) {
        let c = UISwitch()
        c.isOn = d.object(forKey: key) as? Bool ?? def
        c.onTintColor = Self.red
        c.addAction(UIAction { [weak self] _ in
            self?.haptic.selectionChanged()
            self?.d.set(c.isOn, forKey: key)
        }, for: .valueChanged)
        let t = UILabel()
        t.text = text
        t.font = .systemFont(ofSize: 15, weight: .semibold)
        t.textColor = Self.ink
        let texts = UIStackView(arrangedSubviews: [t])
        texts.axis = .vertical
        texts.spacing = 2
        if let sub {
            let s = UILabel()
            s.text = sub
            s.font = .systemFont(ofSize: 11.5)
            s.textColor = Self.dim
            s.numberOfLines = 0
            texts.addArrangedSubview(s)
        }
        let r = UIStackView(arrangedSubviews: [texts, c])
        r.alignment = .center
        r.spacing = 12
        stackOf(p).addArrangedSubview(r)
    }

    private func slider(_ p: UIScrollView, _ text: String, key: String, min: Float, max: Float, def: Float,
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
        let set = { self.presetHint.text = Self.presetHints[p]; self.resHint.text = Self.resHints[r] }
        guard animated else { set(); return }
        UIView.transition(with: presetHint, duration: 0.25, options: .transitionCrossDissolve, animations: { self.presetHint.text = Self.presetHints[p] })
        UIView.transition(with: resHint, duration: 0.25, options: .transitionCrossDissolve, animations: { self.resHint.text = Self.resHints[r] })
    }

    private func showPage(_ i: Int) {
        guard i != current else { return }
        haptic.selectionChanged()
        let old = pageViews[current], new = pageViews[i]
        let dir: CGFloat = i > current ? 1 : -1
        current = i
        new.isHidden = false
        new.contentOffset = .zero
        new.alpha = 0
        new.transform = CGAffineTransform(translationX: 60 * dir, y: 0)
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2, options: []) {
            old.alpha = 0
            old.transform = CGAffineTransform(translationX: -60 * dir, y: 0)
            new.alpha = 1
            new.transform = .identity
        } completion: { _ in
            if old !== self.pageViews[self.current] { old.isHidden = true }
            old.transform = .identity
        }
        staggerRows(of: new, delay: 0.05)
    }

    private func staggerRows(of p: UIScrollView, delay: Double) {
        for (k, r) in stackOf(p).arrangedSubviews.enumerated() {
            r.alpha = 0
            r.transform = CGAffineTransform(translationX: 0, y: 14)
            UIView.animate(withDuration: 0.5, delay: delay + Double(k) * 0.045, usingSpringWithDamping: 0.8,
                           initialSpringVelocity: 0.2, options: [.allowUserInteraction]) {
                r.alpha = 1
                r.transform = .identity
            }
        }
    }

    // ---- start: the exit animation, then the game ----
    private func start() {
        guard !leaving else { return }
        leaving = true
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        play.burst()
        UIView.animate(withDuration: 0.55, delay: 0.1, options: .curveEaseIn) {
            self.card.transform = CGAffineTransform(translationX: 160, y: 0).rotated(by: 0.05)
            self.card.alpha = 0
            self.tagline.alpha = 0
            self.version.alpha = 0
            self.rule?.alpha = 0
        }
        for (i, l) in titleBox.arrangedSubviews.enumerated() {
            UIView.animate(withDuration: 0.5, delay: 0.15 + Double(i) * 0.03, options: .curveEaseIn) {
                l.alpha = 0
                l.transform = CGAffineTransform(translationX: 0, y: 20)
            }
        }
        let black = UIView(frame: view.bounds)
        black.backgroundColor = .black
        black.alpha = 0
        view.addSubview(black)
        UIView.animate(withDuration: 0.5, delay: 0.45, options: .curveEaseIn) {
            black.alpha = 1
            self.backdrop.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
        } completion: { _ in
            self.backdrop.stopAnimating()
            self.done = true
        }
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

/// The tabs at the top of the card, with an underline that slides to the chosen one.
final class TabStrip: UIView {
    var onSelect: ((Int) -> Void)?
    private var buttons: [UIButton] = []
    private let bar = UIView()
    private let row = UIStackView()
    private var selected = 0

    init(items: [(String, String)]) {
        super.init(frame: .zero)
        bar.backgroundColor = LauncherController.red
        bar.layer.cornerRadius = 1.5
        bar.layer.shadowColor = LauncherController.red.cgColor
        bar.layer.shadowOpacity = 0.9
        bar.layer.shadowRadius = 6
        bar.layer.shadowOffset = .zero
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        addSubview(bar)
        for (i, (t, icon)) in items.enumerated() {
            var cfg = UIButton.Configuration.plain()
            cfg.title = t
            cfg.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            cfg.imagePlacement = .top
            cfg.imagePadding = 3
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a
                a.font = .systemFont(ofSize: 12, weight: .bold)
                return a
            }
            let b = UIButton(configuration: cfg)
            b.tintColor = i == 0 ? LauncherController.ink : LauncherController.dim
            b.configurationUpdateHandler = { b in
                b.titleLabel?.numberOfLines = 1
                b.titleLabel?.adjustsFontSizeToFitWidth = true
                b.titleLabel?.minimumScaleFactor = 0.7
            }
            b.addAction(UIAction { [weak self] _ in self?.select(i) }, for: .touchUpInside)
            buttons.append(b)
            row.addArrangedSubview(b)
        }
        let line = UIView()
        line.backgroundColor = UIColor(white: 1, alpha: 0.08)
        line.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(line, at: 0)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1), line.heightAnchor.constraint(equalToConstant: 1),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func barFrame(_ i: Int) -> CGRect {
        let f = buttons[i].convert(buttons[i].bounds, to: self)
        let w = min(f.width * 0.6, 90)
        return CGRect(x: f.midX - w / 2, y: bounds.height - 3, width: w, height: 3)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        row.layoutIfNeeded()
        if bar.layer.animationKeys() == nil { bar.frame = barFrame(selected) }
    }

    private func select(_ i: Int) {
        guard i != selected else { return }
        selected = i
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0.4, options: []) {
            self.bar.frame = self.barFrame(i)
            for (k, b) in self.buttons.enumerated() { b.tintColor = k == i ? LauncherController.ink : LauncherController.dim }
        }
        onSelect?(i)
    }
}

/// "Играть": a red pill with a slow light sweep and a breathing glow; it bursts on tap.
final class PlayButton: UIControl {
    private let fill = CAGradientLayer()
    private let shine = CAGradientLayer()
    private let label = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "play.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        fill.colors = [UIColor(red: 0.90, green: 0.20, blue: 0.16, alpha: 1).cgColor, UIColor(red: 0.55, green: 0.07, blue: 0.06, alpha: 1).cgColor]
        fill.startPoint = CGPoint(x: 0, y: 0)
        fill.endPoint = CGPoint(x: 1, y: 1)
        fill.cornerCurve = .continuous
        layer.addSublayer(fill)
        shine.colors = [UIColor(white: 1, alpha: 0).cgColor, UIColor(white: 1, alpha: 0.35).cgColor, UIColor(white: 1, alpha: 0).cgColor]
        shine.locations = [0.35, 0.5, 0.65]
        shine.startPoint = CGPoint(x: 0, y: 0.3)
        shine.endPoint = CGPoint(x: 1, y: 0.7)
        fill.addSublayer(shine)
        layer.shadowColor = LauncherController.red.cgColor
        layer.shadowOpacity = 0.6
        layer.shadowRadius = 16
        layer.shadowOffset = .zero
        icon.tintColor = .white
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)
        label.attributedText = NSAttributedString(string: "ИГРАТЬ", attributes: [
            .kern: 3.0, .font: UIFont.systemFont(ofSize: 20, weight: .heavy), .foregroundColor: UIColor.white])
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.centerXAnchor.constraint(equalTo: centerXAnchor), row.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        fill.cornerRadius = bounds.height / 2
        fill.masksToBounds = true
        shine.frame = CGRect(x: -bounds.width, y: 0, width: bounds.width * 3, height: bounds.height)
        CATransaction.commit()
    }

    func startIdle() {
        let sweep = CABasicAnimation(keyPath: "transform.translation.x")
        sweep.fromValue = -bounds.width
        sweep.toValue = bounds.width
        sweep.duration = 1.4
        let group = CAAnimationGroup()
        group.animations = [sweep]
        group.duration = 3.2
        group.repeatCount = .infinity
        shine.add(group, forKey: "sweep")
        let glow = CABasicAnimation(keyPath: "shadowRadius")
        glow.fromValue = 10
        glow.toValue = 26
        glow.duration = 1.6
        glow.autoreverses = true
        glow.repeatCount = .infinity
        glow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(glow, forKey: "glow")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0.5, options: [.allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            }
        }
    }

    func burst() {
        let ring = CAShapeLayer()
        ring.path = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = UIColor(red: 1, green: 0.4, blue: 0.3, alpha: 1).cgColor
        ring.lineWidth = 3
        ring.frame = bounds
        layer.addSublayer(ring)
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.toValue = 1.5
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [scale, fade]
        g.duration = 0.6
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        ring.add(g, forKey: nil)
        UIView.animate(withDuration: 0.12, animations: { self.transform = CGAffineTransform(scaleX: 1.06, y: 1.06) }) { _ in
            UIView.animate(withDuration: 0.4, delay: 0.1, options: .curveEaseIn) {
                self.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
                self.alpha = 0
            }
        }
    }
}

/// A night city of the 1940s, drawn in code: sky gradient, a moon haze, two layers of skyline with windows that
/// light up and go out, falling snow, slow fog and a vignette.
final class LauncherBackdrop: UIView {
    private let sky = CAGradientLayer()
    private let haze = CAGradientLayer()
    private let far = CAShapeLayer()
    private let near = CAShapeLayer()
    private let windows = CALayer()
    private let snow = CAEmitterLayer()
    private let fog1 = CAGradientLayer()
    private let fog2 = CAGradientLayer()
    private let vignette = CAGradientLayer()
    private var built = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        sky.colors = [UIColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1).cgColor,
                      UIColor(red: 0.16, green: 0.10, blue: 0.09, alpha: 1).cgColor,
                      UIColor(red: 0.30, green: 0.15, blue: 0.09, alpha: 1).cgColor]
        sky.locations = [0, 0.6, 1]
        layer.addSublayer(sky)
        haze.type = .radial
        haze.colors = [UIColor(red: 1, green: 0.75, blue: 0.45, alpha: 0.35).cgColor, UIColor(red: 1, green: 0.6, blue: 0.3, alpha: 0).cgColor]
        haze.startPoint = CGPoint(x: 0.5, y: 0.5)
        haze.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(haze)
        far.fillColor = UIColor(red: 0.10, green: 0.08, blue: 0.09, alpha: 1).cgColor
        layer.addSublayer(far)
        layer.addSublayer(windows)
        near.fillColor = UIColor(red: 0.03, green: 0.025, blue: 0.03, alpha: 1).cgColor
        layer.addSublayer(near)
        for f in [fog1, fog2] {
            f.type = .radial
            f.colors = [UIColor(white: 0.85, alpha: 0.10).cgColor, UIColor(white: 0.85, alpha: 0).cgColor]
            f.startPoint = CGPoint(x: 0.5, y: 0.5)
            f.endPoint = CGPoint(x: 1, y: 1)
            layer.addSublayer(f)
        }
        layer.addSublayer(snow)
        vignette.type = .radial
        vignette.colors = [UIColor.clear.cgColor, UIColor(white: 0, alpha: 0.75).cgColor]
        vignette.locations = [0.45, 1]
        vignette.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignette.endPoint = CGPoint(x: 1.15, y: 1.15)
        layer.addSublayer(vignette)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != built, bounds.width > 0 else { return }
        built = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = bounds.width, h = bounds.height
        sky.frame = bounds
        vignette.frame = bounds
        far.frame = bounds
        near.frame = bounds
        windows.frame = bounds
        haze.frame = CGRect(x: w * 0.25, y: h * 0.05, width: w * 0.9, height: h * 0.9)
        fog1.frame = CGRect(x: -w * 0.2, y: h * 0.45, width: w * 0.9, height: h * 0.5)
        fog2.frame = CGRect(x: w * 0.4, y: h * 0.55, width: w * 0.9, height: h * 0.45)
        buildSkyline(w: w, h: h)
        snow.frame = bounds
        snow.emitterPosition = CGPoint(x: w / 2, y: -10)
        snow.emitterSize = CGSize(width: w * 1.3, height: 1)
        snow.emitterShape = .line
        CATransaction.commit()
    }

    private func buildSkyline(w: CGFloat, h: CGFloat) {
        var seed: UInt64 = 0x1945
        func rnd() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 10000) / 10000
        }
        windows.sublayers?.forEach { $0.removeFromSuperlayer() }
        for (shape, base, tall, lit) in [(far, h * 0.70, h * 0.42, true), (near, h * 0.84, h * 0.30, false)] {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: h))
            var x: CGFloat = -10
            while x < w + 10 {
                let bw = 30 + rnd() * 70
                let top = base - rnd() * tall
                path.addLine(to: CGPoint(x: x, y: top))
                if rnd() > 0.7 {  // a stepped crown or a spire, the 1940s look
                    path.addLine(to: CGPoint(x: x + bw * 0.2, y: top))
                    path.addLine(to: CGPoint(x: x + bw * 0.2, y: top - 14))
                    path.addLine(to: CGPoint(x: x + bw * 0.45, y: top - 14))
                    path.addLine(to: CGPoint(x: x + bw * 0.5, y: top - 40 - rnd() * 30))
                    path.addLine(to: CGPoint(x: x + bw * 0.55, y: top - 14))
                    path.addLine(to: CGPoint(x: x + bw * 0.8, y: top - 14))
                    path.addLine(to: CGPoint(x: x + bw * 0.8, y: top))
                }
                path.addLine(to: CGPoint(x: x + bw, y: top))
                if lit {
                    var wy = top + 10
                    while wy < h - 8 {
                        var wx = x + 6
                        while wx < x + bw - 8 {
                            if rnd() > 0.72 {
                                let l = CALayer()
                                l.frame = CGRect(x: wx, y: wy, width: 4, height: 6)
                                let warm = rnd()
                                l.backgroundColor = UIColor(red: 1, green: 0.72 + warm * 0.2, blue: 0.35 + warm * 0.2, alpha: 0.55 + rnd() * 0.4).cgColor
                                if rnd() > 0.8 {
                                    let a = CABasicAnimation(keyPath: "opacity")
                                    a.fromValue = 1
                                    a.toValue = 0.1
                                    a.duration = 2 + Double(rnd()) * 6
                                    a.beginTime = CACurrentMediaTime() + Double(rnd()) * 6
                                    a.autoreverses = true
                                    a.repeatCount = .infinity
                                    l.add(a, forKey: "blink")
                                }
                                windows.addSublayer(l)
                            }
                            wx += 10
                        }
                        wy += 13
                    }
                }
                x += bw + rnd() * 4
            }
            path.addLine(to: CGPoint(x: w + 10, y: h))
            path.close()
            shape.path = path.cgPath
        }
    }

    func startAnimating() {
        let flake = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 8, height: 8))
        }
        let cell = CAEmitterCell()
        cell.contents = flake.cgImage
        cell.birthRate = 30
        cell.lifetime = 14
        cell.velocity = 34
        cell.velocityRange = 18
        cell.emissionLongitude = .pi
        cell.emissionRange = .pi / 8
        cell.xAcceleration = 6
        cell.yAcceleration = 4
        cell.scale = 0.2
        cell.scaleRange = 0.12
        cell.alphaRange = 0.5
        cell.alphaSpeed = -0.04
        cell.spin = 0.4
        cell.spinRange = 1
        snow.emitterCells = [cell]
        snow.beginTime = CACurrentMediaTime() - 8  // the screen opens with snow already falling
        for (f, dx, t) in [(fog1, 120.0, 18.0), (fog2, -140.0, 23.0)] {
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = 0
            a.toValue = dx
            a.duration = t
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            f.add(a, forKey: "drift")
        }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.8
        pulse.toValue = 1
        pulse.duration = 5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        haze.add(pulse, forKey: "pulse")
        // a slow push into the city
        let push = CABasicAnimation(keyPath: "transform.scale")
        push.fromValue = 1
        push.toValue = 1.06
        push.duration = 30
        push.autoreverses = true
        push.repeatCount = .infinity
        push.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        for l in [far, windows, near] { l.add(push, forKey: "push") }
    }

    func stopAnimating() {
        snow.birthRate = 0
        layer.sublayers?.forEach { $0.removeAllAnimations() }
        windows.sublayers?.forEach { $0.removeAllAnimations() }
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
