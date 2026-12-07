import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    let delegate = UIApplication.shared.delegate as? AppDelegate
    for activity in connectionOptions.userActivities {
      if let url = activity.webpageURL { delegate?.captureRecoveryReturn(url) }
    }
    for item in connectionOptions.urlContexts { delegate?.captureRecoveryReturn(item.url) }
  }
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for item in URLContexts where isInterCityRecoveryURL(item.url) {
      (UIApplication.shared.delegate as? AppDelegate)?.captureRecoveryReturn(item.url)
    }
    let forwarded = Set(URLContexts.filter {
      !isInterCityRecoveryURL($0.url)
    })
    if forwarded.isEmpty { return }
    super.scene(scene, openURLContexts: forwarded)
  }
  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if let url = userActivity.webpageURL, isInterCityRecoveryURL(url) {
      (UIApplication.shared.delegate as? AppDelegate)?.captureRecoveryReturn(url)
      return
    }
    super.scene(scene, continue: userActivity)
  }
}
