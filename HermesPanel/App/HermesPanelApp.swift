import SwiftUI
import UIKit
import UserNotifications
import ChunUI

/// Attaches ChunUI's dedicated Toast and BottomAlert overlay windows to each active scene.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        Task { @MainActor in
            ChunUIBridge.attachWindows(to: windowScene)
        }
    }
}

/// Reconnects the background URLSession on relaunch and routes local notification
/// taps (including cold launches) to `AppStore`.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Holds a notification tap payload when the user cold-launches the app from
    /// a notification before `AppStore` finishes attaching its observer.
    static var pendingNotificationRoute: [AnyHashable: Any]?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated {
            ChunUIBridge.configure()
        }
        UNUserNotificationCenter.current().delegate = self
        BackgroundTurnRunner.shared.activate()
        BackgroundTurnRunner.shared.requestNotificationPermission()
        CrashDiagnostics.shared.start()
        Diagnostics.shared.record(.lifecycle)
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        BackgroundTurnRunner.shared.completionHandler = completionHandler
        BackgroundTurnRunner.shared.activate()
    }

    // Foreground notifications are suppressed because the in-app UI already shows status.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        DispatchQueue.main.async {
            Self.pendingNotificationRoute = userInfo
            NotificationCenter.default.post(name: LocalNotifications.routeRequested,
                                            object: nil,
                                            userInfo: userInfo)
        }
        completionHandler()
    }
}

@main
struct HermesPanelApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    init() {
        ChunUIBridge.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Color.cc.primary)
                .onAppear {
                    ChunUIBridge.attachActiveSceneIfNeeded()
                }
                .onOpenURL { url in
                    store.handleIncomingURL(url)
                }
        }
    }
}
