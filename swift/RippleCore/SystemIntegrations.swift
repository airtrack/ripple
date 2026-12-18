import Foundation
@preconcurrency import UserNotifications

public protocol DownloadNotifier: Sendable {
    func requestAuthorizationIfNeeded()
    func notifyDownloadCompleted(torrentID: UInt32, name: String, totalBytes: UInt64)
}

public final class SystemDownloadNotifier: DownloadNotifier, @unchecked Sendable {
    private let lock = NSLock()
    private var hasRequestedAuth = false

    public init() {}

    public static var isAvailableInCurrentBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public func requestAuthorizationIfNeeded() {
        guard Self.isAvailableInCurrentBundle else { return }
        lock.lock()
        let shouldRequest = !hasRequestedAuth
        hasRequestedAuth = true
        lock.unlock()

        guard shouldRequest else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func notifyDownloadCompleted(torrentID: UInt32, name: String, totalBytes: UInt64) {
        guard Self.isAvailableInCurrentBundle else { return }
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = RippleL10n.string("Download Complete")
        content.body = RippleL10n.format("%@ (%@)", name, RippleFormatters.bytes(totalBytes))
        content.sound = .default
        content.userInfo = ["torrentID": Int(torrentID)]

        let request = UNNotificationRequest(
            identifier: "ripple.completed.\(torrentID).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

@MainActor
public final class SleepPreventionController {
    private var activityToken: NSObjectProtocol?

    public init() {}

    public var isPreventingSleep: Bool {
        activityToken != nil
    }

    public func update(shouldPreventSleep: Bool) {
        if shouldPreventSleep {
            guard activityToken == nil else { return }
            activityToken = ProcessInfo.processInfo.beginActivity(
                options: [
                    .idleSystemSleepDisabled,
                    .suddenTerminationDisabled,
                    .automaticTerminationDisabled,
                ],
                reason: "Ripple active BitTorrent transfers"
            )
        } else if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    public func end() {
        update(shouldPreventSleep: false)
    }
}
