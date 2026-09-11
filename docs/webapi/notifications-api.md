# Notifications API

The [Web Notifications API](https://developer.mozilla.org/en-US/docs/Web/API/Notifications_API)
(`window.Notification`) is not implemented by WebKit in an embedded `WKWebView` —
in a stock web view `window.Notification` is `undefined`. Pages that feature-detect
it (Google Calendar, for one) conclude notifications are impossible and fall back to
a blocking `alert()` for reminders.

Deepscape polyfills it with a JavaScript shim that forwards each `new
Notification(...)` to native code. A granted notification does two things:

1. **Highlights the tab** (and its parent tabs) — the same in-app signal a Terminal's
   desktop notification produces.
2. **Shows a macOS Notification Center banner**, when Deepscape has the system's
   permission to post notifications.

This is implemented in `Deepscape/NotificationAPIBridge.swift` (the shim + consent
gate) and `Deepscape/SystemNotificationForwarder.swift` (the banner + click routing).

## What's supported

- `window.Notification` constructor: `new Notification(title, { body, icon, tag, data, … })`
- `Notification.permission` — `'default'`, `'granted'`, or `'denied'`
- `Notification.requestPermission()` — Promise and legacy callback forms
- Instance events: `onshow`, `onclick`, `onclose`, `onerror`, plus
  `addEventListener` / `removeEventListener`
- `notification.close()`

Clicking a banner focuses the tab that posted it and fires that notification's
`onclick`.

## Permissions

Two separate layers:

**Per-origin consent (the web permission).** Each website origin must be granted
permission once before it can post anything — a highlight or a banner. This is what
`Notification.permission` and `Notification.requestPermission()` report. The decision
is remembered per origin (host, plus `:port` when non-default) in
`~/.deepscape/permissions.db3`.

- The consent prompt appears on an explicit `Notification.requestPermission()` **and**
  lazily on the first `new Notification(...)` from an undecided origin.
- A denied origin posts nothing (its `new Notification(...)` is a no-op), so the page
  keeps whatever fallback it has.

**macOS system authorization (the banner).** The macOS Notification Center banner is
shown only when the user has allowed Deepscape to send notifications (the standard
system prompt, requested the first time any surface actually notifies). If that is
declined, banners are skipped but **tab highlighting still works** — the two are
independent. Terminal desktop notifications flow through the same forwarder, so they
appear in Notification Center too.

## Settings

Two toggles in **Settings → Notifications** control the system-notification behavior:

- **Use system notifications** (on by default) — the master switch for the whole
  system-notification feature: Notification Center banners, the macOS permission
  request, and the **Allow Notifications…** app-menu item (shown until macOS has
  authorized Deepscape; when the permission was previously denied, it opens System
  Settings → Notifications). When off, notifications only highlight their tab.
- **Notify even when the tab is active** (off by default, requires the above) — by
  default a notification from the tab you're currently viewing is fully suppressed
  (it's already in front). Turn this on to still get a system banner for it; the tab
  ring stays suppressed since you're already there.

Availability:

- **Secure contexts only** — HTTPS, `file:`, `deepscape:`, and `http:` on loopback
  hosts (`localhost`, `127.0.0.1`, `::1`). Plaintext `http:` pages get nothing.
- **The main frame, and same-origin nested iframes.** Cross-origin iframes (ads,
  trackers, third-party embeds) cannot post notifications.

The secure-context, iframe, and per-origin consent rules are enforced natively, not
just in the injected script, so a page cannot bypass them. The polyfill installs only
when the native API is absent, so it is inert in any future WebKit that ships the real
thing.

## What's not supported

- **Notification icons** (`options.icon`) — accepted but not yet rendered on the
  banner.
- **`tag` coalescing, `actions`, `renotify`, `requireInteraction`, `silent`,
  `vibrate`** — accepted for compatibility but not applied.
- **The Push API / service-worker notifications**
  (`ServiceWorkerRegistration.showNotification`, `PushManager`). Only page-context
  `new Notification(...)` is supported.

## Example

```js
if (Notification.permission !== 'granted') {
  await Notification.requestPermission();
}
if (Notification.permission === 'granted') {
  const n = new Notification('Meeting in 10 minutes', { body: 'Standup — Room 4' });
  n.onclick = () => { window.focus(); /* navigate to the event … */ };
}
```

## Implementation notes

- The native side (`NotificationAPIBridge`) is a `WKScriptMessageHandlerWithReply`
  registered under the message-handler name `notificationAPI`, following the same
  pattern as `DeepscapeBridge` and `FileSystemAPIBridge`.
- A granted notification is emitted into Deepscape's existing notification pipeline
  (`SurfaceRegistry.deliverNotification` → `EventBus`), the same path a Terminal
  uses — so tab highlighting and the system forwarder are ordinary subscribers of one
  event stream.
- When you're already looking at the posting tab (it's active and its window is
  focused), the notification is suppressed by default — no ring and no banner — unless
  **Notify even when the tab is active** is enabled, which posts a non-persisted event:
  the forwarder shows a banner but the tab strip never rings.
- Per-origin grants live in the shared `~/.deepscape/permissions.db3` (a single
  `permissions` table keyed by origin + feature), so other per-origin permissions can
  adopt the same store later.
