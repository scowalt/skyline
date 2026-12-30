import SkylineCore
import SkylineKit
import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var model: AppModel?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let move = UNNotificationAction(identifier: Self.moveAction, title: "Move to Another Flight", options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "arrow.triangle.swap"))
        center.setNotificationCategories([UNNotificationCategory(identifier: "FLIGHT_CANCELLED", actions: [move], intentIdentifiers: [])])
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await model?.didRegisterForRemoteNotifications(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        NativeFailure.pushRegistration.report(unlessExpected: error)
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await model?.refresh()
        return .newData
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["flight_id"] as? String else { return }
        model?.open(FlightID(id), moving: response.actionIdentifier == Self.moveAction)
    }

    private static let moveAction = "MOVE_FLIGHT"

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@main
struct SkylineApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = AppModel(launchArguments: ProcessInfo.processInfo.arguments)

    var body: some Scene {
        WindowGroup {
            FlightListView(model: model)
                .preferredColorScheme(.light)
                .tint(CockpitTheme.accent)
                .task {
                    delegate.model = model
                    await model.start()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    guard newPhase == .active else { return }
                    Task { await model.refreshOnForeground() }
                }
        }
    }
}
