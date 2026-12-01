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

/// The game language, asked before every start (the last choice comes first): 0 Russian (pc/sds_ru), 1 English
/// (pc/sds_en). Shown on its own window: SDL has not created one yet (main.cpp).
@_cdecl("m2_ios_choose_language")
public func m2IosChooseLanguage() -> Int32 {
    var scene: UIWindowScene?
    for _ in 0..<500 where scene == nil {
        scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if scene == nil { CFRunLoopRunInMode(.defaultMode, 0.01, true) }
    }
    guard let scene else { return -1 }
    let window = UIWindow(windowScene: scene)
    let root = UIViewController()
    root.view.backgroundColor = .black
    window.rootViewController = root
    window.makeKeyAndVisible()
    let last = UserDefaults.standard.object(forKey: "gameLanguage") as? Int ?? 0
    var chosen: Int32 = -1
    let alert = UIAlertController(title: "Mafia II", message: "Язык игры / Game language", preferredStyle: .alert)
    let options: [(String, Int32)] = [("Русский", 0), ("English", 1)]
    for (title, value) in (last == 1 ? options.reversed() : options) {
        alert.addAction(UIAlertAction(title: title, style: .default) { _ in chosen = value })
    }
    root.present(alert, animated: false)
    while chosen < 0 { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
    UserDefaults.standard.set(Int(chosen), forKey: "gameLanguage")
    window.isHidden = true
    return chosen
}
