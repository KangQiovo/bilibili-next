import UIKit

final class MobileApplicationDelegate: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                   options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    // SwiftUI installs its own scene delegate around this configuration. Passing
    // session.configuration back can make that delegate forward to itself.
    let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
    if #available(iOS 27.1, *), DuoDevice.isSupported, session.role == .windowApplication {
      configuration.delegateClass = DuoDisplaySceneDelegate.self
    } else {
      configuration.delegateClass = nil
    }
    return configuration
  }
}

/// The system reports physical display moves even when a sheet covers the SwiftUI root.
/// Window bounds, safe areas and hinge angles can all change without a display move.
@available(iOS 27.1, *)
final class DuoDisplaySceneDelegate: NSObject, UIWindowSceneDelegate {
  private var lastActiveDisplay: CGSize?
  private var transitionView: UIVisualEffectView?

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    lastActiveDisplay = (scene as? UIWindowScene).map(displayFootprint)
  }

  func sceneDidBecomeActive(_ scene: UIScene) {
    if let windowScene = scene as? UIWindowScene { updateDisplay(in: windowScene) }
  }

  func windowScene(_ windowScene: UIWindowScene, didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry) {
    if windowScene.activationState == .foregroundActive { updateDisplay(in: windowScene) }
  }

  func sceneWillResignActive(_ scene: UIScene) { dismissEffect() }

  func sceneDidEnterBackground(_ scene: UIScene) {
    // Opening the app on a different display is a fresh appearance.
    lastActiveDisplay = nil
    dismissEffect()
  }

  func sceneDidDisconnect(_ scene: UIScene) {
    lastActiveDisplay = nil
    dismissEffect()
  }

  private func displayFootprint(_ scene: UIWindowScene) -> CGSize {
    let size = scene.screen.nativeBounds.size
    return CGSize(width: min(size.width, size.height), height: max(size.width, size.height))
  }

  private func updateDisplay(in scene: UIWindowScene) {
    let display = displayFootprint(scene)
    guard display.width > 0, display.height > 0 else { return }
    let previous = lastActiveDisplay
    lastActiveDisplay = display
    guard let previous, previous != display else { return }
    dismissEffect()
    let defaults = UserDefaults.standard
    guard !UIAccessibility.isReduceMotionEnabled, !UIAccessibility.isReduceTransparencyEnabled,
          defaults.object(forKey: "interfaceAnimations") == nil || defaults.bool(forKey: "interfaceAnimations"),
          let window = scene.keyWindow, window.windowLevel == .normal else { return }

    let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    material.frame = window.bounds
    material.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    material.isUserInteractionEnabled = false
    material.accessibilityElementsHidden = true
    window.addSubview(material)
    transitionView = material

    // Reveal the live view hierarchy alongside UIKit when it supplies a transition.
    // UIKit also reports committed display moves that have no public coordinator.
    var controller = window.rootViewController
    while let presented = controller?.presentedViewController { controller = presented }
    let finish = { [weak self, weak material] in
      guard let self, let material, self.transitionView === material else { return }
      self.dismissEffect()
    }
    if let coordinator = controller?.transitionCoordinator, coordinator.isAnimated,
       coordinator.animate(alongsideTransition: { _ in material.effect = nil },
                           completion: { _ in finish() }) { return }
    UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
      material.effect = nil
    } completion: { _ in finish() }
  }

  private func dismissEffect() {
    transitionView?.removeFromSuperview()
    transitionView = nil
  }
}
