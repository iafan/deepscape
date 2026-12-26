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

    // MARK: - Action categories

    /// `MemoryGuard`'s warning for a visible tab over the memory limit: Recycle frees the
    /// memory in place, Suspend parks the tab on its open card.
    static let memoryLimitCategoryID = "tabMemoryLimit"
    private static let recycleActionID = "recycle"
    private static let suspendActionID = "suspend"
    private static let memoryLimitCategory = UNNotificationCategory(
        identifier: memoryLimitCategoryID,
        actions: [
            UNNotificationAction(identifier: recycleActionID, title: "Recycle"),
            UNNotificationAction(identifier: suspendActionID, title: "Suspend"),
        ],
        intentIdentifiers: []
    )

    /// Subscribe to the notification pipeline and become the click delegate. Call once at
    /// launch, before any notification can fire.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories([Self.memoryLimitCategory])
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
        let tag = event.payload["tag"]
        let silent = event.payload["silent"] == "true"
        let icon = event.payload["icon"]
        let category = event.payload["category"]

        ensureAuthorized { [weak self] granted in
            guard granted, let self else { return }
            // tag coalescing: notifications sharing a tag within a tab reuse one identifier, so
            // a newer one replaces the older banner (matching the web `tag` semantics). Without
            // a tag, each notification is unique.
            let requestID: String
            if let tag, let surfaceID {
                requestID = Self.requestID(surfaceID: surfaceID, tag: tag)
            } else {
                requestID = UUID().uuidString
            }
            self.routes[requestID] = Route(surfaceID: surfaceID, jsNotificationId: jsId)
            if let jsId { self.requestForJSId[jsId] = requestID }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = silent ? nil : .default
            if let category { content.categoryIdentifier = category }

            // Icon (URL or data:) becomes a banner thumbnail. Loading may hit the network, so
            // build the attachment first, then post — degrading to no thumbnail on any failure.
            Self.loadAttachment(icon: icon) { attachment in
                if let attachment { content.attachments = [attachment] }
                let request = UNNotificationRequest(identifier: requestID, content: content, trigger: nil)
                UNUserNotificationCenter.current().add(request) { error in
                    if let error {
                        sessionLog("SystemNotificationForwarder: add failed: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    // MARK: - Icon attachments

    /// Resolve an `options.icon` string to a `UNNotificationAttachment`, or nil. Handles
    /// `data:` URLs inline and fetches http(s) URLs; anything else (an emoji, a bad URL, a
    /// failed fetch) yields nil so the banner just has no thumbnail.
    private static func loadAttachment(icon: String?, completion: @escaping (UNNotificationAttachment?) -> Void) {
        guard let icon, let url = URL(string: icon) else { completion(nil); return }
        switch url.scheme?.lowercased() {
        case "data":
            completion(attachmentFromDataURL(icon))
        case "http", "https":
            URLSession.shared.dataTask(with: url) { data, response, _ in
                guard let data else { completion(nil); return }
                completion(writeAttachment(data: data, ext: fileExtension(url: url, mime: response?.mimeType)))
            }.resume()
        default:
            completion(nil)
        }
    }

    private static func attachmentFromDataURL(_ string: String) -> UNNotificationAttachment? {
        guard string.hasPrefix("data:"), let comma = string.firstIndex(of: ",") else { return nil }
        let meta = string[string.index(string.startIndex, offsetBy: 5)..<comma]
        let payload = String(string[string.index(after: comma)...])
        let mime = meta.split(separator: ";").first.map(String.init)
        let data: Data? = meta.contains(";base64")
            ? Data(base64Encoded: payload)
            : payload.removingPercentEncoding?.data(using: .utf8)
        guard let data else { return nil }
        return writeAttachment(data: data, ext: fileExtension(url: nil, mime: mime))
    }

    private static func writeAttachment(data: Data, ext: String) -> UNNotificationAttachment? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ds-notif-icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(UUID().uuidString + (ext.isEmpty ? "" : ".\(ext)"))
        do {
            try data.write(to: fileURL)
            return try UNNotificationAttachment(identifier: UUID().uuidString, url: fileURL, options: nil)
        } catch {
            sessionLog("SystemNotificationForwarder: icon attachment failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func fileExtension(url: URL?, mime: String?) -> String {
        switch mime?.lowercased() {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/heic": return "heic"
        default: break
        }
        if let ext = url?.pathExtension, !ext.isEmpty { return ext }
        return "png"
    }

    /// Withdraw a still-showing banner when the page calls `notification.close()`.
    func withdraw(webNotificationId jsId: String) {
        guard let requestID = requestForJSId.removeValue(forKey: jsId) else { return }
        withdraw(requestID: requestID)
    }

    /// Withdraw the banner posted for a surface with `tag`, once what it was about is settled.
    func withdraw(surfaceID: UUID, tag: String) {
        withdraw(requestID: Self.requestID(surfaceID: surfaceID, tag: tag))
    }

    private static func requestID(surfaceID: UUID, tag: String) -> String {
        "tag:\(surfaceID.uuidString):\(tag)"
    }

    private func withdraw(requestID: String) {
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
    // page's `onclick` for web notifications. An action button runs its action on the tab
    // in place instead.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let requestID = response.notification.request.identifier
        let route = routes[requestID]
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            if let surfaceID = route?.surfaceID, action == Self.recycleActionID {
                MemoryGuard.shared.recycle(surfaceID: surfaceID)
            } else if let surfaceID = route?.surfaceID, action == Self.suspendActionID {
                MemoryGuard.shared.suspend(surfaceID: surfaceID)
            } else if let surfaceID = route?.surfaceID {
                SurfaceRegistry.shared.revealSurface(surfaceID: surfaceID)
                if let jsId = route?.jsNotificationId,
                   let webView = SurfaceRegistry.shared.coordinator(for: surfaceID)?.wkWebView {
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
