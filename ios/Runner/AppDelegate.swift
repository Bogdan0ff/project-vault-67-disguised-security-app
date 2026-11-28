import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var privacyView: UIView?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Cover the UI before iOS takes the app-switcher snapshot.
  override func applicationWillResignActive(_ application: UIApplication) {
    super.applicationWillResignActive(application)
    showPrivacyOverlay()
  }

  // Remove the cover once the app is fully active again.
  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    removePrivacyOverlay()
  }

  private func showPrivacyOverlay() {
    guard privacyView == nil, let window = window else { return }
    let overlay = UIView(frame: window.bounds)
    overlay.backgroundColor = UIColor.black
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]

    let lockView = UIImageView(image: UIImage(systemName: "lock.fill"))
    lockView.tintColor = UIColor.white.withAlphaComponent(0.25)
    lockView.contentMode = .scaleAspectFit
    let size: CGFloat = 72
    lockView.frame = CGRect(
      x: (window.bounds.width  - size) / 2,
      y: (window.bounds.height - size) / 2,
      width: size, height: size
    )
    overlay.addSubview(lockView)
    window.addSubview(overlay)
    privacyView = overlay
  }

  private func removePrivacyOverlay() {
    privacyView?.removeFromSuperview()
    privacyView = nil
  }
}
