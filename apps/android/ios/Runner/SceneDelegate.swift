import SwiftUI
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var store: SonaraStore?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene,
              let app = UIApplication.shared.delegate as? AppDelegate else { return }
        let model = app.sonara
        store = model
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: SonaraRoot().environment(model))
        self.window = window
        model.window = window
        window.makeKeyAndVisible()
        model.start()
        self.scene(scene, openURLContexts: connectionOptions.urlContexts)
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        let files = contexts.map(\.url).filter(\.isFileURL)
        if !files.isEmpty { store?.open(files) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        store?.sceneActive = true
        store?.lifecycle(background: false)
    }
    func sceneWillResignActive(_ scene: UIScene) { store?.sceneActive = false }
    func sceneDidEnterBackground(_ scene: UIScene) { store?.lifecycle(background: true) }
}
