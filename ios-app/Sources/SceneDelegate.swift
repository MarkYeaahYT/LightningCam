import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = CameraViewController()
        window.makeKeyAndVisible()
        self.window = window
    }

    private var savedBrightness: CGFloat?

    func sceneDidBecomeActive(_ scene: UIScene) {
        UIApplication.shared.isIdleTimerDisabled = true
        if savedBrightness == nil {
            savedBrightness = UIScreen.main.brightness
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        UIApplication.shared.isIdleTimerDisabled = false
        if let original = savedBrightness {
            UIScreen.main.brightness = original
        }
    }
}
