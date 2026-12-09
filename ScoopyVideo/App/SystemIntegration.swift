import AppKit
import UserNotifications

/// Notifications and the Dock badge.
@MainActor
enum SystemIntegration {
    private static var didRequestAuthorization = false

    static func requestNotificationAuthorizationIfNeeded() {
        guard !didRequestAuthorization, AppSettings.notifyOnCompletion else { return }
        didRequestAuthorization = true
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    static func notifyCompleted(title: String) {
        post(title: String(localized: "Download Complete"), body: title)
    }

    static func notifyFailed(title: String, message: String) {
        post(title: String(localized: "Download Failed"), body: "\(title) — \(message)")
    }

    private static func post(title: String, body: String) {
        guard AppSettings.notifyOnCompletion, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    static let clipboardCategory = "scoopy.clipboard-video"
    static let downloadAction = "scoopy.download"
    static let chooseAction = "scoopy.choose"

    /// Registers the actions shown on "video found" notifications.
    static func registerNotificationCategories() {
        let download = UNNotificationAction(identifier: downloadAction, title: String(localized: "Download"), options: [])
        let choose = UNNotificationAction(identifier: chooseAction, title: String(localized: "Choose Quality…"), options: [.foreground])
        let category = UNNotificationCategory(identifier: clipboardCategory, actions: [download, choose], intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Offers a copied link's media while Scoopy is in the background.
    static func notifyClipboardVideo(_ suggestion: ClipboardSuggestion) {
        guard !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Video found in copied link")
        content.subtitle = suggestion.result.title
        content.body = [suggestion.result.siteName, suggestion.media?.summary].compactMap { $0 }.joined(separator: " · ")
        content.categoryIdentifier = clipboardCategory
        content.userInfo = ["suggestionID": suggestion.id.uuidString]
        let request = UNNotificationRequest(identifier: suggestion.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Shows the number of active downloads on the Dock icon.
    static func updateDockBadge(activeCount: Int) {
        NSApp.dockTile.badgeLabel = activeCount > 0 ? "\(activeCount)" : nil
    }
}

/// Routes notification actions back to the clipboard suggestion.
@MainActor
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate {
    var onAction: ((_ actionIdentifier: String, _ suggestionID: UUID?) -> Void)?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let id = (response.notification.request.content.userInfo["suggestionID"] as? String).flatMap(UUID.init(uuidString:))
        await handle(action, id: id)
    }

    private func handle(_ action: String, id: UUID?) {
        onAction?(action, id)
    }
}
