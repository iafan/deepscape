//
//  NotificationAPIBridge.swift
//  Deepscape
//
//  Native-backed polyfill for the Web Notifications API. WKWebView does not implement
//  `window.Notification`, so pages that feature-detect it (e.g. Google Calendar) fall back
//  to a blocking `alert()` for reminders. An injected JS shim defines `window.Notification`
//  and forwards each `new Notification(...)` here.
//
//  This bridge's only job is the per-origin consent gate. Once an origin is granted, a
//  notification is emitted into Deepscape's existing notification pipeline
//  (`SurfaceRegistry.deliverNotification` → `EventBus`), exactly like a Terminal's desktop
//  notification — so it highlights the tab, and `SystemNotificationForwarder` mirrors it to
//  the macOS Notification Center. The bridge never talks to `UNUserNotificationCenter`.
//
//  See docs/internal/notifications-api-bridge.md.
//

import WebKit

/// Web-notification metadata that travels with a granted notification through the pipeline,
/// so the system-notification forwarder can apply the options macOS supports. Terminal
/// notifications carry none of this (their pipeline entries pass `web: nil`).
struct WebNotificationMeta {
    /// The JS `Notification` instance id, so a banner click can fire the page's `onclick`.
    let jsId: String
    /// `options.icon` — a URL (http/https or data:) to show as the banner thumbnail. nil/empty
    /// or an emoji (not an image) yields no thumbnail, matching Chrome/Safari.
    let icon: String?
    /// `options.tag` — notifications sharing a tag (within a tab) replace each other.
    let tag: String?
    /// `options.silent` — suppress the notification sound.
    let silent: Bool
}

final class NotificationAPIBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var webView: WKWebView?
    /// The owning coordinator, so an emitted notification reaches the browser surface's
    /// `onWebNotification` closure (wired in `TabViewStore.wireBrowserCoordinator`).
    weak var coordinator: WebView.Coordinator?

    static let userScript = WKUserScript(
        source: jsSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        // Same gates as the file-system bridge: no cross-origin embed and no plaintext page
        // may drive native notifications.
        guard WebFrameGuards.isAllowed(message.frameInfo, topURL: webView?.url),
              WebFrameGuards.isSecureContext(message.frameInfo) else {
            replyHandler(["permission": "denied"], nil)
            return
        }
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            replyHandler(nil, "Invalid message format")
            return
        }

        let origin = WebFrameGuards.originKey(message.frameInfo)

        switch action {
        case "queryPermission":
            replyHandler(["permission": permissionString(for: origin)], nil)

        case "requestPermission":
            resolvePermission(origin: origin, frame: message.frameInfo) { status in
                replyHandler(["permission": Self.string(status)], nil)
            }

        case "show":
            resolvePermission(origin: origin, frame: message.frameInfo) { [weak self] status in
                if status == .granted {
                    let title = body["title"] as? String ?? ""
                    let options = body["options"] as? [String: Any]
                    let notifBody = options?["body"] as? String ?? ""
                    let jsId = body["id"] as? String ?? UUID().uuidString
                    let icon = (options?["icon"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    let tag = (options?["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    let silent = options?["silent"] as? Bool ?? false
                    let meta = WebNotificationMeta(jsId: jsId, icon: icon, tag: tag, silent: silent)
                    self?.coordinator?.onWebNotification?(title, notifBody, meta)
                }
                replyHandler(["permission": Self.string(status)], nil)
            }

        case "close":
            if let jsId = body["id"] as? String {
                SystemNotificationForwarder.shared.withdraw(webNotificationId: jsId)
            }
            replyHandler(["ok": true], nil)

        default:
            replyHandler(nil, "Unknown action: \(action)")
        }
    }

    // MARK: - Consent

    private func permissionString(for origin: String) -> String {
        Self.string(PermissionStore.shared.status(origin: origin, feature: .notifications))
    }

    private static func string(_ status: PermissionStatus) -> String {
        switch status {
        case .granted: return "granted"
        case .denied: return "denied"
        case .default: return "default"
        }
    }

    /// Resolve the effective permission for an origin, prompting once if still undecided.
    /// A decided origin resolves immediately; an undecided one shows a native consent
    /// sheet and persists the answer. This is what makes both an explicit
    /// `requestPermission()` and a lazy first `new Notification(...)` prompt exactly once.
    private func resolvePermission(origin: String, frame: WKFrameInfo, completion: @escaping (PermissionStatus) -> Void) {
        let current = PermissionStore.shared.status(origin: origin, feature: .notifications)
        guard current == .default else {
            completion(current)
            return
        }
        promptForConsent(frame: frame) { granted in
            let status: PermissionStatus = granted ? .granted : .denied
            PermissionStore.shared.set(status, origin: origin, feature: .notifications)
            completion(status)
        }
    }

    private func promptForConsent(frame: WKFrameInfo, completion: @escaping (Bool) -> Void) {
        let display = WebFrameGuards.originDisplay(frame)
        let alert = NSAlert()
        alert.messageText = "Allow \(display.subject) to send notifications?"
        alert.informativeText = "\(display.capitalized) wants to show notifications. You can change this later."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don’t Allow")

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completion(response == .alertFirstButtonReturn)
        }
        if let window = webView?.window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

// MARK: - Injected JS polyfill

private let jsSource = """
(function() {
    if (window.Notification && window.Notification.__deepscape) return;
    // Secure contexts only (native side enforces this too).
    if (!window.isSecureContext) return;
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.notificationAPI;
    if (!mh) return;

    function post(msg) { return mh.postMessage(msg); }

    var permission = 'default';
    // Live instances by id, so native can dispatch click/close/show back to the right one.
    var instances = {};

    // Ask native for this origin's stored decision (async — the getter returns the cached
    // value until this lands, which matches how a fresh, undecided origin already reads).
    post({ action: 'queryPermission' }).then(function(res) {
        if (res && res.permission) permission = res.permission;
    }).catch(function() {});

    function uid() {
        return 'n-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2);
    }

    function requestPermission(callback) {
        var p = post({ action: 'requestPermission' }).then(function(res) {
            permission = (res && res.permission) || 'default';
            if (typeof callback === 'function') callback(permission);
            return permission;
        });
        // Support both the callback and Promise forms.
        return callback ? undefined : p;
    }

    function Notification(title, options) {
        options = options || {};
        this.title = String(title == null ? '' : title);
        this.body = options.body || '';
        this.icon = options.icon || '';
        this.tag = options.tag || '';
        this.data = options.data;
        this.lang = options.lang || '';
        this.dir = options.dir || 'auto';
        this.onclick = null;
        this.onshow = null;
        this.onclose = null;
        this.onerror = null;
        this._id = uid();
        this._listeners = {};
        instances[this._id] = this;

        var self = this;
        post({ action: 'show', id: this._id, title: this.title, options: options })
            .then(function(res) {
                var granted = res && res.permission === 'granted';
                self._dispatch(granted ? 'show' : 'error');
                if (!granted) delete instances[self._id];
            })
            .catch(function() { self._dispatch('error'); });
    }

    Notification.prototype.close = function() {
        post({ action: 'close', id: this._id }).catch(function() {});
        this._dispatch('close');
        delete instances[this._id];
    };

    Notification.prototype.addEventListener = function(type, fn) {
        (this._listeners[type] = this._listeners[type] || []).push(fn);
    };

    Notification.prototype.removeEventListener = function(type, fn) {
        var list = this._listeners[type];
        if (!list) return;
        this._listeners[type] = list.filter(function(f) { return f !== fn; });
    };

    Notification.prototype._dispatch = function(type) {
        var evt;
        try { evt = new Event(type); } catch (e) { evt = { type: type }; }
        try { evt.target = this; } catch (e) {}
        var handler = this['on' + type];
        if (typeof handler === 'function') { try { handler.call(this, evt); } catch (e) {} }
        (this._listeners[type] || []).forEach(function(fn) { try { fn.call(this, evt); } catch (e) {} }, this);
    };

    Object.defineProperty(Notification, 'permission', {
        get: function() { return permission; },
        enumerable: true
    });
    Notification.requestPermission = requestPermission;
    Notification.maxActions = 0;
    Notification.__deepscape = true;

    // Native → page: dispatch an event to a live instance (e.g. a banner click).
    window.__dsNotify = {
        _emit: function(id, type) {
            var inst = instances[id];
            if (inst) inst._dispatch(type);
        }
    };

    window.Notification = Notification;
})();
"""
