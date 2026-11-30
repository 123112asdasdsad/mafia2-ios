// iOS 27 requires the scene lifecycle (apps without it are stopped at launch). The app has one window scene; SDL puts
// its window on it (apple/patches/sdl2-uikit-scenes.patch). Nothing else to do here: SDL's app delegate runs the game.
import UIKit

@objc(SceneDelegate)
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        // A window SDL created before the scene connected joins it.
        for w in UIApplication.shared.windows where w.windowScene == nil { w.windowScene = scene }
    }

    func sceneWillResignActive(_ scene: UIScene) { m2_surface_gone() }
    func sceneDidBecomeActive(_ scene: UIScene) { m2_surface_ready() }
}
