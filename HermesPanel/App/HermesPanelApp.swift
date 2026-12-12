import SwiftUI
import UIKit

/// Only exists to reconnect the background URLSession: iOS calls
/// `handleEventsForBackgroundURLSession` when it relaunches the app to deliver a
/// finished background turn.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundTurnRunner.shared.activate()
        BackgroundTurnRunner.shared.requestNotificationPermission()
        return true
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        BackgroundTurnRunner.shared.completionHandler = completionHandler
        BackgroundTurnRunner.shared.activate()
    }
}

@main
struct HermesPanelApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Theme.accent)
        }
    }
}
