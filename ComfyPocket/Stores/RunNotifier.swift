import Foundation
import UserNotifications

/// Local notifications for run outcomes.
///
/// The WebSocket only survives a short grace period after the app leaves the
/// foreground, so treat these as "you switched to Safari for a few seconds"
/// alerts rather than a background monitoring guarantee.
@MainActor
final class RunNotifier {
    static let shared = RunNotifier()

    private var isAuthorized = false
    private var hasAsked = false

    private init() {}

    func requestAuthorizationIfNeeded() async {
        guard !hasAsked else { return }
        hasAsked = true
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            isAuthorized = true
        case .notDetermined:
            // Provisional delivery means no permission dialog on first launch;
            // notifications arrive quietly until the user promotes them.
            isAuthorized = (try? await center.requestAuthorization(options: [.alert, .sound, .provisional])) ?? false
        default:
            isAuthorized = false
        }
    }

    func runFinished(name: String, duration: TimeInterval) {
        post(title: "Render finished", body: "\(name) — \(duration.runClock)")
    }

    func runFailed(name: String, message: String) {
        post(title: "Render failed", body: "\(name): \(message.prefix(140))")
    }

    private func post(title: String, body: String) {
        guard isAuthorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
