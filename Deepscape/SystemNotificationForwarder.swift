//
//  SystemNotificationForwarder.swift
//  Deepscape
//
//  Mirrors Deepscape's in-app notifications to the macOS Notification Center. It is one
//  independent subscriber of `EventBus` "notification" events — the same events that
//  highlight a tab — so it forwards notifications from *any* source: Terminal desktop
//  notifications and (consent-gated) web `Notification`s alike, with no source-specific code.
//
//  Nothing in the emission path knows this exists; it is purely additive. macOS
//  authorization is owned here (requested lazily, read silently), so declining it simply
//  means no banners while tab highlighting keeps working.
//
//  See docs/internal/notifications-api-bridge.md.
//

import AppKit
import Combine
import UserNotifications
import WebKit

final class SystemNotificationForwarder: NSObject, UNUserNotificationCenterDelegate, ObservableObject {
    static let shared = SystemNotificationForwarder()

    /// Whether macOS has explicitly authorized Deepscape to post notifications. App-wide OS
    /// state, not per-origin consent — refreshed at launch and whenever the app becomes active,
    /// since the user can change it in System Settings behind our back.
    @Published private(set) var isAuthorized = false

    /// Whether to offer the "Allow Notifications…" menu item: system notifications are enabled
    /// in Settings *and* macOS has not yet authorized us. Recomputed by `refreshAuthorization`.
    @Published private(set) var showAllowNotificationsItem = false

    /// The Settings key gating the whole system-notification feature (banners, permission
    /// requests, the menu item). Tab highlighting is independent and unaffected.
    static let useSystemKey = "notifications.useSystem"

    /// What a delivered banner should focus/notify when clicked.
    private struct Route {
        let surfaceID: UUID?
        /// The web `Notification` instance id, so a click can fire the page's `onclick`.
        /// nil for terminal-origin notifications (no JS callback).
        let jsNotificationId: String?
    }

    private var routes: [String: Route] = [:]          // request identifier → route
    private var requestForJSId: [String: String] = [:] // web notification id → request identifier
    private var cancellable: AnyCancellable?

    private override init() { super.init() }

    /// Subscribe to the notification pipeline and become the click delegate. Call once at
    /// launch, before any notification can fire.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        cancellable = EventBus.shared.published
            .filter { $0.type == "notification" }
            .sink { [weak self] event in self?.forward(event) }
        refreshAuthorization()
    }

    // MARK: - Menu-driven authorization

    /// Re-read the OS authorization status (silently) and publish it. Call at launch and on
    /// `applicationDidBecomeActive`, so the menu reflects changes made in System Settings.
    func refreshAuthorization() {
        let useSystem = SettingsStore.shared.bool(forKey: Self.useSystemKey)
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let authorized = settings.authorizationStatus == .authorized
            DispatchQueue.main.async {
                guard let self else { return }
                if self.isAuthorized != authorized { self.isAuthorized = authorized }
                let show = useSystem && !authorized
                if self.showAllowNotificationsItem != show { self.showAllowNotificationsItem = show }
            }
        }
    }

    /// Drive the "Allow Notifications…" menu item. When macOS has never been asked, show its
    /// one-time system prompt. When the user previously declined, macOS won't prompt again —
    /// send them to the System Settings notifications pane to flip it. When already granted,
    /// just refresh (the menu item shouldn't have been visible).
    func requestOrOpenSettings() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                switch settings.authorizationStatus {
                case .notDetermined:
                    center.requestAuthorization(options: [.alert, .sound]) { _, _ in
                        self?.refreshAuthorization()
                    }
                case .denied:
                    self?.openSystemNotificationSettings()
                default:
                    self?.refreshAuthorization()
                }
            }
        }
    }

    private func openSystemNotificationSettings() {
        // Open System Settings → Notifications, best-effort deep-linked to Deepscape's own row
        // by appending the bundle id. The `?id=<bundleID>` anchor reliably selected the app on
        // pre-Ventura System Preferences; on Ventura+ System Settings the anchor is unreliable
        // (Apple removed the public hook), so it may just land on the Notifications section and
        // the user scrolls to Deepscape. Ventura+ pane identifier first, older one as fallback.
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let idQuery = bundleID.isEmpty ? "" : "?id=\(bundleID)"
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension\(idQuery)",
            "x-apple.systempreferences:com.apple.preference.notifications\(idQuery)"
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }

    // MARK: - Forwarding

    private func forward(_ event: Event) {
        // System notifications are opt-out via Settings; when off we post no banners and
        // request no OS permission. Tab highlighting is a separate subscriber, unaffected.
        guard SettingsStore.shared.bool(forKey: Self.useSystemKey) else { return }
        let title = event.title ?? ""
        let body = event.body ?? ""
        guard !title.isEmpty || !body.isEmpty else { return }
        let surfaceID = event.payload["surfaceID"].flatMap { UUID(uuidString: $0) }
        let jsId = event.payload["notificationId"]

        ensureAuthorized { [weak self] granted in
            guard granted, let self else { return }
            let requestID = UUID().uuidString
            self.routes[requestID] = Route(surfaceID: surfaceID, jsNotificationId: jsId)
            if let jsId { self.requestForJSId[jsId] = requestID }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let request = UNNotificationRequest(identifier: requestID, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    debugLog("SystemNotificationForwarder: add failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Withdraw a still-showing banner when the page calls `notification.close()`.
    func withdraw(webNotificationId jsId: String) {
        guard let requestID = requestForJSId.removeValue(forKey: jsId) else { return }
        routes.removeValue(forKey: requestID)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestID])
        center.removeDeliveredNotifications(withIdentifiers: [requestID])
    }

    // MARK: - Authorization (owned here, read silently, requested lazily)

    private func ensureAuthorized(_ completion: @escaping (Bool) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                DispatchQueue.main.async { completion(true) }
            case .denied:
                DispatchQueue.main.async { completion(false) }
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    DispatchQueue.main.async {
                        self.refreshAuthorization()
                        completion(granted)
                    }
                }
            @unknown default:
                DispatchQueue.main.async { completion(false) }
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    // A banner was clicked: focus the owning tab for both sources; additionally fire the
    // page's `onclick` for web notifications.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let requestID = response.notification.request.identifier
        let route = routes[requestID]
        DispatchQueue.main.async {
            if let surfaceID = route?.surfaceID {
                SurfaceRegistry.shared.revealSurface(surfaceID: surfaceID)
                if let jsId = route?.jsNotificationId,
                   let webView = SurfaceRegistry.shared.coordinators[surfaceID]?.wkWebView {
                    let escaped = jsId.replacingOccurrences(of: "'", with: "\\'")
                    webView.evaluateJavaScript("window.__dsNotify && window.__dsNotify._emit('\(escaped)','click')")
                }
            }
            completionHandler()
        }
    }

    // Show the banner even when Deepscape is frontmost. The focused-tab case (no banner when
    // you're already looking at the tab) is handled upstream by pipeline suppression.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
