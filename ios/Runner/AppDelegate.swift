import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = (scene as? UIWindowScene) else { return }

    let appDelegate = UIApplication.shared.delegate as! AppDelegate
    let window = UIWindow(windowScene: windowScene)
    self.window = window
    appDelegate.window = window

    let flutterViewController = FlutterViewController(project: nil, initialRoute: nil, nibName: nil, bundle: nil)
    
    // 이 씬의 뷰 컨트롤러 엔진에 네이티브 플러그인들을 수동 연동/등록합니다.
    GeneratedPluginRegistrant.register(with: flutterViewController)
    
    window.rootViewController = flutterViewController
    window.makeKeyAndVisible()
  }
}
