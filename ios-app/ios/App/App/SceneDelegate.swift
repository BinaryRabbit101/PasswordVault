import UIKit
import Capacitor

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = AppViewController()
        window?.makeKeyAndVisible()

        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)

        // Cold launch from a 2FA setup link: keep the code; AppViewController opens the page
        // once it is on screen.
        for context in connectionOptions.urlContexts {
            CorgiVaultPlugin.handle(url: context.url)
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        // Already running: a 2FA setup link opens the setup page straight away.
        var gotCode = false
        for context in URLContexts where CorgiVaultPlugin.handle(url: context.url) {
            gotCode = true
        }
        if gotCode {
            CorgiVaultPlugin.openSetupPage(in: window?.rootViewController)
        }
        SceneDelegateProxy.shared.scene(scene, openURLContexts: URLContexts)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        SceneDelegateProxy.shared.scene(scene, continue: userActivity)
    }

    /// Keep iOS's list of logins current (docs/ios-app.md): new or renamed items show in the
    /// QuickType bar after the next time the app comes to the front.
    func sceneDidBecomeActive(_ scene: UIScene) {
        IdentitySync.refreshQuietly()
    }
}
