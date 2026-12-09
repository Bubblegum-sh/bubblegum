import AppKit
import BubblegumCore
import UserNotifications

/// macOS notification banners and the Dock badge (N-3, N-4, N-5).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Called when the user clicks a notification for a session.
    var onOpen: ((UUID) -> Void)?

    /// UNUserNotificationCenter needs a real app bundle; it traps when run as a bare executable.
    private let available = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"

    /// `requestPermission` false on the first launch: the welcome window's Allow… asks instead
    /// (BUB-41). Once the user has answered, asking again shows nothing.
    func setUp(requestPermission: Bool = true) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        if requestPermission {
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    /// BUB-41: the macOS notification permission. nil when notifications are unavailable (a bare
    /// executable, not the app bundle).
    func permission() async -> UNAuthorizationStatus? {
        guard available else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Shows the macOS permission prompt (only the first time) and returns the resulting status.
    func requestPermission() async -> UNAuthorizationStatus? {
        guard available else { return nil }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return await permission()
    }

    /// System Settings › Notifications › Bubblegum, for a permission turned off there.
    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    func post(_ alert: SessionAlert) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.subtitle = alert.subtitle
        content.body = alert.body
        content.sound = .default
        content.threadIdentifier = alert.sessionId.uuidString
        content.userInfo = ["sessionId": alert.sessionId.uuidString]
        // One banner per session: a newer one replaces the previous.
        let request = UNNotificationRequest(identifier: alert.sessionId.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func clear(sessionId: UUID) {
        guard available else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [sessionId.uuidString])
    }

    func setBadge(_ count: Int) {
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // The store only posts for sessions that are not focused, so show it even when the app is active.
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let idString = response.notification.request.content.userInfo["sessionId"] as? String
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            if let idString, let id = UUID(uuidString: idString) { self.onOpen?(id) }
        }
    }
}
