import AppKit
import UserNotifications

/// Opt-in weekly check: scans for pre-selected, safe-to-remove items while Spruce is running
/// (it lives in the menu bar) and posts one local notification when there is a lot to reclaim.
/// Nothing is ever removed by this; the notification only opens a conversation.
final class ReclaimReminder {
    static let shared = ReclaimReminder()

    /// Below this a notification would be noise.
    static let thresholdBytes: Int64 = 2_000_000_000

    private var scheduler: NSBackgroundActivityScheduler?

    func configure(enabled: Bool) {
        scheduler?.invalidate()
        scheduler = nil
        guard enabled else { return }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }

        let activity = NSBackgroundActivityScheduler(identifier: "fmdigitech.Spruce.reclaim-reminder")
        activity.repeats = true
        activity.interval = 7 * 24 * 60 * 60
        activity.tolerance = 24 * 60 * 60
        activity.qualityOfService = .utility
        activity.schedule { completion in
            if activity.shouldDefer {
                completion(.deferred)
                return
            }
            Task { @MainActor in
                await ReclaimReminder.checkAndNotify()
                completion(.finished)
            }
        }
        scheduler = activity
    }

    @MainActor
    static func checkAndNotify() async {
        let result = await JunkScanner.scan(deepScan: false)
        let bytes = result.selectedSize
        guard bytes >= thresholdBytes else { return }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)

        let content = UNMutableNotificationContent()
        content.title = "Spruce can free up \(size)"
        content.body = "Caches, build folders and leftovers are ready to review. Nothing is removed until you choose."
        let request = UNNotificationRequest(identifier: "fmdigitech.Spruce.reclaim", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
