# Web Notifications API bridge — plan

## Problem

`WKWebView` does not implement the Web Notifications API. In a Deepscape browser
tab, `window.Notification` is absent, so `Notification.permission` reads as
unavailable. Pages that feature-detect the API — Google Calendar among them —
conclude notifications are impossible and fall back to a blocking `alert()` for
event reminders.

We want tabs to expose a real `window.Notification` so those pages stop using
`alert()`, and we want a website's notifications to **highlight the tab** (and its
parent tabs) exactly the way a Terminal's desktop notification already does — and,
on top of that, to reach the macOS Notification Center.

## Architecture: one event pipeline, one new subscriber

We do **not** build a second, parallel notification path for the browser, and the
browser bridge does **not** talk to the system notification center itself. Instead
everything flows through the notification mechanism that already exists:

```
source → SurfaceRegistry.deliverNotification(surfaceID:title:body:transient:)
       → (host window's onTabNotification, suppression) → EventBus.post("notification")
       → subscribers
```

Today there is exactly one subscriber of `"notification"` events: the tab-highlight
UI, which rings the source tab and propagates the ring up through its parent tabs.

We add **one new, independent subscriber — a `SystemNotificationForwarder`** — that
mirrors each `"notification"` event into `UNUserNotificationCenter`. It is purely
additive: nothing in the emission path knows the OS notification center exists.

Two payoffs from doing it this way:

- **Terminal surfaces get macOS notifications for free.** They already post
  `"notification"` events (Ghostty `desktop_notification` →
  `container.onNotification` → `deliverNotification`), so the forwarder picks them up
  with no terminal-side change.
- **One place forwards to the OS**, one place owns macOS authorization and click
  routing — no banner logic duplicated inside the web bridge.

### What the browser adds: a consent gate on *entering* the pipeline

The only thing web surfaces need that terminals don't is a gate on whether a source
may emit events **at all**. A terminal is a trusted environment, so it emits freely,
exactly as today. A web origin is untrusted, so it must be **granted consent once**
before its `new Notification(...)` may post anything into the pipeline.

| Source | May emit `"notification"` events? |
|--------|------------------------------------|
| Terminal | Always — trusted environment, unchanged |
| Web origin | Only after one-time per-origin consent |

So there is really just **one gate** (web consent, on the emitting side) and **one
central authorization** (macOS system access, in the forwarder). They are unrelated:

- Web consent decides whether a site emits at all → affects **both** the tab
  highlight and the OS banner, because both are downstream subscribers.
- macOS authorization decides only whether the **forwarder** can post banners. Deny
  it and terminal + web still highlight tabs; nothing reaches Notification Center.

## Permission model

### A. Per-origin web consent (gates whether a web origin may emit)

This is what `Notification.permission` / `Notification.requestPermission()` report
to the page. Backed by a persisted per-origin store (`default | granted | denied`),
keyed by origin (scheme + host + port).

- `Notification.permission` reflects the stored decision for the page's origin
  (`"default"` until the user decides).
- `Notification.requestPermission()` → if already decided, resolve with the stored
  value; otherwise present a native prompt (an `NSAlert` sheet on the tab's window,
  matching `WebView+JavaScriptDialogs.swift`, or a `NoticePanel`), persist the
  result, resolve.
- **Lazy prompt on first use.** `new Notification(...)` on a `default`-state origin
  triggers the same consent prompt (not just an explicit `requestPermission()` call),
  then emits if granted. On an origin already `denied`, it no-ops per spec.

**Storage — a SQLite table in `data.db3`, not `settings.json`.** Deepscape already
splits persistence two ways: `SettingsStore` → `~/.deepscape/settings.json` is the
human-editable, settings-window, FSEvent-synced *tunables* surface (exposed via
`getSettings`/`setSettingValue`), while unbounded machine-local *site data* lives in
the shared `~/.deepscape/data.db3` (one connection owned by `Database`; `URLHistoryStore`
holds the `visits` table there). Per-origin consent is site data, so it belongs with the
latter — keeping it out of the settings surface/search. Plan:

- A `permissions` table in the shared `~/.deepscape/data.db3` — deliberately **generic**,
  so future per-origin grants live in the same table. (Today nothing else is persisted: camera/mic
  are blanket-granted in `WebView.swift`'s `requestMediaCapturePermissionFor` with no
  store or prompt — WebKit's macOS TCC prompt is the only gate. This table is a
  natural home to later give those real per-origin memory as `feature = 'camera'` /
  `'mic'` rows; out of scope here, noted so the schema is built with it in mind.)
- **One table with a `feature` discriminator**, not a table per permission type — so
  every permission a given origin holds is one `WHERE origin = ?` away, and a new
  permission type is just new rows (no schema/query change):

  ```sql
  CREATE TABLE IF NOT EXISTS permissions (
      origin     TEXT NOT NULL,      -- 'example.com', 'localhost:12345'
      feature    TEXT NOT NULL,      -- 'notifications', later 'camera', 'mic', …
      status     INTEGER NOT NULL,   -- 1 = granted, 0 = denied
      updated_at REAL NOT NULL,      -- unix seconds of this decision
      PRIMARY KEY (origin, feature)
  );
  ```

  Notifications is just `feature = 'notifications'`. Absent row ⇒ `default`
  (undecided). An `UPSERT` (`INSERT … ON CONFLICT(origin, feature) DO UPDATE`)
  records/overwrites a decision with its timestamp. "All permissions for an origin"
  is `SELECT feature, status, updated_at FROM permissions WHERE origin = ?`; the
  table-per-type alternative would force a hand-written `UNION`/`JOIN` re-edited for
  every new feature, so we don't use it.
- **Origin form:** host, plus `:port` only when non-default — i.e. what the JS
  `location.host` gives (`example.com`, `localhost:12345`). Decide during
  implementation whether to fold scheme in; consent is only ever offered on secure
  contexts (the shim installs only there), so host is a reasonable key. Keep it
  consistent between the write path (bridge) and the store.
- Mirror `URLHistoryStore`'s SQLite idiom: `import SQLite3`, `sqlite3_open_v2` with
  `SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE`, prepared statements, `SQLITE_TRANSIENT`.
- A thin `NotificationPermissionStore` wraps this table scoped to `feature =
  'notifications'` (`status(for:) -> .default/.granted/.denied`, `set(_:for:)`), so
  callers never spell the feature string. **v1 is silent persistence**; a "manage
  granted sites" pane is a later layer over the same table (the `updated_at` column is
  there so such a UI can show/sort by when each grant was made, across all features).

### B. macOS system authorization (owned by the forwarder; gates OS banners for *all* sources)

The app's own `UNUserNotificationCenter` authorization, requested **lazily** by the
forwarder the first time it actually has an event to forward — so the OS prompt
never appears until some surface (web or terminal) genuinely notifies.

**We can read the current status without ever prompting.** `getNotificationSettings`
reports `authorizationStatus` (`.notDetermined / .denied / .authorized / .provisional
/ .ephemeral`) silently; only `requestAuthorization(options:)` shows the dialog, and
only when status is `.notDetermined`. So the forwarder's per-event flow is:

- `.authorized` / `.provisional` → post the banner.
- `.denied` → skip, and never prompt (the OS won't re-prompt anyway).
- `.notDetermined` → fire the single `requestAuthorization` (this is the one dialog);
  post if it comes back granted.

Either way tab highlighting (the other subscriber) is unaffected. The silent status
read also drives any "OS banners are off" hint without nagging.

## Architecture — the browser bridge, mirroring `FileSystemAPIBridge`

This is structurally identical to the File System Access polyfill already in the
tree, so follow that template closely.

### JS shim (`WKUserScript`, `.atDocumentStart`, `forMainFrameOnly: false`, `.page` world)

Defines on `window`:

- `Notification` constructor storing `title` + options (`body`, `icon`, `tag`,
  `silent`, `requireInteraction`, `data`).
- `Notification.permission` (getter reading a value the shim caches, refreshed from
  native).
- `Notification.requestPermission()` → `postMessage {action:"requestPermission"}`,
  returns a Promise resolving to the granted string. Support both the
  callback and Promise forms.
- Instance `.close()` → `postMessage {action:"close", id}`.
- Instance events `onclick` / `onshow` / `onclose` / `onerror` plus
  `addEventListener`, fired when native calls back (`window.__dsNotify._emit(id,event)`).
- On construction, `postMessage {action:"show", id, title, options, origin}`.

Guard installation like the FS shim: **secure context only**, and decline to
install off a secure context.

### Native handler (`NotificationAPIBridge: WKScriptMessageHandlerWithReply`)

Registered in `WebView.swift` alongside the existing handlers:

```swift
config.userContentController.addScriptMessageHandler(
    coordinator.notificationBridge, contentWorld: .page, name: "notificationAPI")
```

Reuse the FS bridge's frame guards verbatim: `isFrameAllowed` (main frame, or
nested only when same-origin with the top document — no cross-origin ad iframe
firing notifications) and `isSecureContext`. Consider extracting these two helpers
into a shared place since a third bridge now needs them (surface with the user per
the repo's "avoid duplicated logic" preference).

Actions — the bridge's whole job is the consent gate, then hand off to the existing
pipeline. It never touches `UNUserNotificationCenter`.

- `requestPermission` → consult/prompt the per-origin store (layer A), reply with the
  resulting permission string.
- `show` →
  1. **The gate:** check layer-A consent for the origin; if not `granted`, reply an
     error / no-op and emit *nothing*.
  2. **Emit into the pipeline:** call `onWebNotification(title, body, transient)` — a
     new Coordinator closure (see wiring) that reaches
     `SurfaceRegistry.shared.deliverNotification(...)`. From here it is
     indistinguishable from a terminal notification; both subscribers (tab highlight,
     forwarder) act on it.
  3. Reply with the assigned id.
- `close` → emit the JS `close` event; ask the forwarder to withdraw the OS
  notification for that id (see event↔notification identity below).

### Coordinator wiring (mirror the terminal path)

The terminal wires its notification in `TabViewStore.createView`:

```swift
container.onNotification = { notifTitle, body in
    SurfaceRegistry.shared.deliverNotification(
        surfaceID: surfaceID, title: notifTitle, body: body, transient: true)
}
```

Add the exact analogue for browser surfaces. Give the `Coordinator` (or the bridge)
an `onWebNotification` closure and set it in `createView` for the browser case so it
calls `SurfaceRegistry.shared.deliverNotification(surfaceID:..., transient:)` — but
only after the bridge's consent gate has passed. Routing through `SurfaceRegistry`
(not a captured window) is what makes a moved/re-parented tab notify whichever window
currently hosts it — same reason the terminal path does.

### The system-notification forwarder

A new `SystemNotificationForwarder` (a small `@MainActor` singleton, or a service
owned at app launch) subscribes to `"notification"` events and forwards them to the
OS. Wiring points:

- **Subscription.** Observe new `"notification"` events from `EventBus`. `EventBus`
  today only appends to a `@Published [Event]`; add a dedicated
  `PassthroughSubject<Event, Never>` (or similar per-event signal) in `post(...)` so
  the forwarder gets clean per-event delivery instead of diffing the array. The
  existing tab-highlight subscriber keeps using `$events` unchanged.
- **Forward.** For each event: lazily ensure macOS authorization (layer B); if
  authorized, build a `UNMutableNotificationContent` (`title`/`body` from the event)
  and post a `UNNotificationRequest`. Keep a map `requestIdentifier ↔ (sourceTabID,
  jsNotificationId)` for click routing and for `close`/`tag` coalescing
  (`threadIdentifier`).
- **Authorization owned here**, once, for every source — so terminals and web tabs
  share the same lazy prompt and the same graceful "declined ⇒ no banners, highlight
  still works" behavior.

### Suppression applies to both subscribers, upstream — by design

The existing suppression in `ContentView.onTabNotification` runs **before**
`EventBus.post`: when `transient` and the tab is already active **and** its window is
focused, the event is dropped and never enters the bus. Because the forwarder is just
another bus subscriber, that same suppression now also skips the OS banner for the
focused tab — which is the behavior browsers already have (no banner for the tab
you're looking at). One rule, both subscribers, no extra code.

Decide whether web notifications should be `transient: true` (recommended — matches
terminal and gives the browser-like "no banner/ring when focused") or always fire. If
we ever need a banner even when the ring is suppressed, we'd move the fan-out point
below the suppression check; not needed for v1.

### Click handling (in the forwarder)

Set the forwarder as `UNUserNotificationCenterDelegate` at app launch (`DeepscapeApp`
/ app delegate):

- `userNotificationCenter(_:didReceive:)` → **decided behavior: focus the tab for
  both sources; additionally fire `onclick` for web.** Look up `(sourceTabID, jsId)`
  from the request identifier, activate Deepscape, focus the window/pane/tab that owns
  the surface (via `SurfaceRegistry`) — for terminal **and** web. Then, for web
  notifications only, evaluate JS to fire the page's `onclick` for that id (a terminal
  has no JS callback).
- `userNotificationCenter(_:willPresent:)` → return `[.banner, .sound]` so banners
  can show even when Deepscape is frontmost (the focused-tab case is already handled
  upstream by suppression).

## API surface — start minimal, grow toward spec

Calendar needs `title`, `body`, `icon`, and `onclick`. Start there. Then layer in
`tag` coalescing, `silent`, `requireInteraction`, `data`, `actions`, and the
`onshow`/`onclose`/`onerror` events to approach full `Notification` compliance.

Explicitly out of scope: the Push API / service-worker push
(`ServiceWorkerRegistration.showNotification`, `PushManager`). This bridge covers
page-context `new Notification(...)` only.

## Why not native WebKit notifications / Web Push

Embedded `WKWebView` notification/Web-Push plumbing is partly SPI and underbaked,
and gives us far less control — we could not, for instance, drive the tab-highlight
sink or a custom per-origin permission UI. The bridge slots into the existing
`FileSystemAPIBridge` / `DeepscapeBridge` architecture and keeps full control.

## Implementation checklist

**The forwarder (benefits terminal + web):**

- [x] Per-event signal on `EventBus.post` (`published: PassthroughSubject<Event,
      Never>`); `$events` left for the highlighter.
- [x] `SystemNotificationForwarder` — subscribes to `"notification"` events, lazily
      requests (and silently reads) `UNUserNotificationCenter` authorization, posts
      banners; skips gracefully when unauthorized.
- [x] Forwarder as `UNUserNotificationCenterDelegate` (started in `DeepscapeApp`) for
      `didReceive` (focus tab via `SurfaceRegistry.revealSurface`, fire web `onclick`)
      and `willPresent`. `requestIdentifier → (surfaceID, jsId)` map + `close` withdraw.
- [ ] Verify a Terminal `desktop_notification` now also produces an OS banner. *(needs
      in-app test)*

**The browser bridge:**

- [x] `NotificationAPIBridge.swift` — `WKScriptMessageHandlerWithReply` + JS shim;
      consent gate only, no OS calls.
- [x] Register `notificationAPI` message handler in `WebView.swift` and add
      `notificationBridge` to `Coordinator`.
- [x] Extracted shared guards into `WebFrameGuards` (`isAllowed` / `isSecureContext` /
      `originKey`); `FileSystemAPIBridge` now delegates to it.
- [x] `permissions` table in the shared `~/.deepscape/data.db3` (one connection via
      `Database`, mirrors `URLHistoryStore`) — single
      `permissions(origin, feature, status, updated_at, PK(origin, feature))` table via
      `PermissionStore`, scoped by callers to `feature = .notifications`.
- [x] Per-origin consent prompt (`NSAlert` sheet), on explicit `requestPermission()`
      and lazily on first `new Notification()` from an undecided origin.
- [x] `onWebNotification` closure on `Coordinator`, wired in
      `TabViewStore.wireBrowserCoordinator` → `SurfaceRegistry.deliverNotification`,
      called only past the consent gate. Web notifications use `transient: true`.

**Finish:**

- [x] Recompiles (`BUILD SUCCEEDED`). Needs an in-app test with Google Calendar.
- [x] Docs: `docs/webapi/notifications-api.md` + row in `docs/webapi.md`.

**Options supported:** `body`, `icon` (URL/`data:` → `UNNotificationAttachment`),
`tag` (coalesce-within-tab by reusing the request identifier), `silent`
(`content.sound`), and `data` (JS-side, read in `onclick`).

**Not supported — macOS limitations, so Chrome/Safari drop them on macOS too:**
`requireInteraction`, `badge`, `timestamp`, `renotify`, and constructor `actions`/`image`
(the latter are service-worker-only per spec). The Push/service-worker path is out of scope.
```

