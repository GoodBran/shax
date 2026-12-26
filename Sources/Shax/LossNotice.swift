import UserNotifications

/// Tells someone who closed the window that their connection ended by itself.
/// macOS hides it while Span is the active app, where the window already shows the state.
@MainActor
enum LossNotice {
    static let id = "connection-lost"

    /// Ask after the first successful connection, when the reason is clear. macOS only asks once.
    static func prepare() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(_ reason: String) {
        let content = UNMutableNotificationContent()
        content.title = "Connection lost"
        content.body = "Your apps aren’t using the proxy while Span keeps trying. \(reason)"
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
