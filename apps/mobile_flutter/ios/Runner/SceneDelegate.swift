import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    let forwarded = Set(URLContexts.filter {
      !($0.url.scheme == "com.milanium.intercity.recovery" && $0.url.host == "complete")
    })
    if forwarded.isEmpty { return }
    super.scene(scene, openURLContexts: forwarded)
  }
}
