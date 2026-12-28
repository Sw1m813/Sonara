import Flutter
import UIKit

@main
@objc final class AppDelegate: UIResponder, UIApplicationDelegate {
    // One audio engine for the lifetime of the app, independent of the scene.
    @MainActor lazy var sonara = SonaraStore()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        sonara.watch.activate()
        return true
    }
}
