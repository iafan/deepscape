# Incognito mode — implementation plan

An isolated "incognito" mode for a specific `WKWebView` instance (a browser tab, or a
set of tabs) — no cookies, `localStorage`, cache, or credentials shared with normal tabs,
and nothing written to disk.

**Status: implemented** (as "privacy windows"). The plan below is preserved for context;
"How it shipped" at the top records what was actually built.

## How it shipped

Incognito is opened as a **privacy window** with **⌘⇧N** / **File → New Privacy Window**
(`WindowManager.createPrivacyWindow`), but the profile is a **per-tab** property, not a
window one: the window's profile is only the *default for new tabs*. `Surface.profileKind`
(a `ProfileKind`) carries each tab's profile, stamped from the window at browser birth (the
chooser, `makeTab` for config-built browser surfaces, `openURL`/`openURLInNewTab` from the
source tab, and `buildPopup` from the opener). Because a surface keeps its `profileKind` when
its live view moves between windows (the registry reuses it by id), a private tab dragged onto
a normal window **stays private and keeps its badge**; the data store, history suppression,
and "Open Link in New Window" profile all derive from the tab's own `profileKind`, not the
host window. Serialization (`LayoutIO.surfaceConfig`) blanks a private surface to a `.new`
chooser so no private URL is written to disk, and whole privacy windows are still skipped by
session restore.

- **Profiles** (`Profile.swift`). A `Profile` is the per-tab identity, identified by
  `ProfileKind` — `.default`, `.privacy`, or `.named(String)` (named reserved for future
  multi-profile work). It is deliberately **not** browser-specific: it owns per-app-domain
  sessions, today just `browser` (a `BrowserSession` holding the `WKWebsiteDataStore`), with
  room for a terminal (or other) session later. The `.privacy` profile's browser store is
  `WKWebsiteDataStore.nonPersistent()`. `ProfileManager` is the singleton that vends profiles
  by kind; the privacy profile is created on first use and retained for the app's lifetime, so
  **all** private tabs share one in-memory profile (Safari/Chrome-style). It never touches
  disk regardless.
- **Window → default profile.** `WindowController.profile` holds the profile new tabs get
  (assigned by `WindowManager.createWindow(profile:)` before the config is applied);
  `WindowController.isPrivacy` is the convenience flag for the chooser marker. Browser tabs are
  built (in `TabViewStore.createView`) with
  `WebView.createWebView(dataStore: profile.browser.websiteDataStore)` using the *tab's* profile.
- **createWebView** takes `dataStore:` and sets `config.websiteDataStore` (skipped when
  adopting a popup `configuration`, which already carries the opener's store). It records
  `coordinator.usesEphemeralStore` from `config.websiteDataStore.isPersistent`.
- **HTTP credentials.** `AuthChallenge` carries an `ephemeral` flag; `submit` uses
  `.forSession` (in-memory) persistence for ephemeral tabs instead of `.permanent`.
- **UI.** The new-tab chooser (`TabTypeSelectorPane` via `StartPane`) shows a
  "You are in privacy mode." marker (with the `PrivacyMode` asset icon) when
  `windowController.isPrivacy`.
- **Restore.** `SessionManager` (window persistence) skips privacy windows in
  `currentEntries()`, so they aren't serialized or rehydrated.
- **Ad-block** applies to privacy tabs unchanged (they're built through `createWebView`).
- **Terminal** tabs in a privacy window are unchanged.

---

*(Original plan below.)*

## Where we are today

Every tab is built in `WebView.createWebView` (`Deepscape/WebView.swift`) with a plain
`WKWebViewConfiguration()`. We never set `config.websiteDataStore`, so **all tabs share
the default persistent store** — same cookies, `localStorage`, IndexedDB, disk cache,
HSTS cache, service workers, and HTTP credentials. That shared state is exactly what
incognito has to break.

## The core primitive

Incognito in WebKit is fundamentally one line:

```swift
config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
```

A non-persistent store keeps everything in memory. Nothing touches disk, and when the
store is deallocated its data is gone. WebKit also gives each data store its own network
process, so an ephemeral tab is genuinely isolated from normal tabs at the process level —
no shared cookie jar, no shared cache. That part is essentially free.

The real work is three things: **scope, lifecycle, and the leaks that bypass the data
store.**

## 1. Scope — per-tab vs. shared ephemeral session

The decision that shapes the API: do incognito tabs share state with *each other*?

- **One ephemeral store per tab** → every incognito tab is a fresh sandbox. Opening a
  link in a new incognito tab loses the login you just did in the sibling tab. Usually
  feels broken to users.
- **One ephemeral store shared by a "set" of incognito tabs** → matches how Safari/Chrome
  private windows work: private tabs share a session with each other but not with normal
  browsing. This is the recommended model.

So the model is: a single `WKWebsiteDataStore.nonPersistent()` owned by some container
(a window, a workspace, or a global "incognito session" object), and every tab flagged
incognito is handed *that same* store.

## 2. Lifecycle — who retains the store

`nonPersistent()` returns a fresh store each call, and its data lives exactly as long as
the object is retained. Ownership is the whole game:

- Hold **one** reference to the ephemeral store for as long as any incognito tab in the
  set is alive.
- When the last incognito tab closes, drop that reference → data evaporates
  automatically. That deallocation *is* "clear on close."
- Don't persist incognito tabs into session/tab restore. If we serialize open tabs across
  launches, incognito tabs must be excluded, or we'll try to rehydrate a store that no
  longer exists.

Recommended: a single small owner (e.g. an `IncognitoSession`) that vends the shared
store and tracks the live tab count, rather than scattering `nonPersistent()` calls at
each `createWebView` site. One source of truth for "the ephemeral store," so lifecycle
logic lives in one place.

## 3. The leaks — things that bypass the data store

These are the parts that are easy to forget, and one is a concrete bug already in the
code:

- **HTTP credentials.** `AuthChallenge.submit` (`Deepscape/WebView.swift`) uses
  `URLCredential(..., persistence: .permanent)`, which writes into the shared credential
  storage — it survives the ephemeral store and leaks across tabs. In incognito this must
  be `.forSession` (in-memory) at most. **This is the single most important correction.**
- **Downloads.** Files written to disk are inherently persistent; incognito only means we
  don't *record* them — the bytes still land wherever the user saves them. A UX note, not
  something to isolate.
- **Bridges / script state.** `coordinator.bridge`, `fileSystemBridge`, the `deepscape://`
  scheme handler, and the `logger` handler don't route through the website data store. If
  any persists state keyed by tab (history, visited URLs, file access), audit whether an
  incognito tab should be excluded.
- **Ad-block.** `AdBlockManager` applies two tiers to a tab's `WKUserContentController`:
  tier-1 `WKContentRuleList`s compiled into a `WKContentRuleListStore`, and tier-2 injected
  `WKUserScript`s (cosmetic + scriptlet). Both are read-only rule data / stateless injected
  JS — no per-tab persistent state, so they're safe to share across normal and incognito
  tabs; keep applying them. The runtime on/off setting (`enableAdblock`) is global and lives
  on the manager, not the data store, so it's orthogonal to incognito. Incognito tabs are
  still built through `createWebView`, so they register with the manager like any browser
  tab and pick all of this up unchanged.
- **Custom user agent.** The fixed `customUserAgent` is good — incognito tabs should *not*
  carry a distinct fingerprint. Leave it identical to normal tabs.
- **Process pool.** Don't try to share a `WKProcessPool` across the persistent and
  ephemeral stores — modern WebKit binds the network process to the data store; let it do
  that. No manual pool management.

## Threading it through the API

The clean addition mirrors the existing `enableAdBlock: Bool` flag on `createWebView`.
Two options:

- **Pass the store in** — add `dataStore: WKWebsiteDataStore? = nil` (caller passes the
  shared ephemeral store; `nil` = default persistent). Most explicit and testable; keeps
  `createWebView` a pure factory and puts session/lifecycle policy in the caller, where
  retention decisions belong. **Recommended.**
- **Pass a flag** — add `incognito: Bool = false` and let `createWebView` pull the shared
  store from the `IncognitoSession` owner. Simpler call sites, but couples the factory to
  the session singleton.

## Rough shape

```
IncognitoSession (owns the single nonPersistent store, tracks live tab count)
        │  vends store
        ▼
createWebView(dataStore:)  →  config.websiteDataStore = <that store>
        │
        ├─ AuthChallenge → .forSession when store is ephemeral
        ├─ tab-restore   → skip incognito tabs
        └─ UI            → visual marker per tab (and don't record history)
```

## Open questions

1. **Scope:** shared session across all incognito tabs (Safari-style), or truly per-tab
   sandboxes?
2. **Boundary:** is incognito a property of individual tabs mixed into a normal window, or
   a whole window/workspace that's incognito? This changes where the session owner lives.
3. Do we persist/restore open tabs across launches, and do we keep any history that
   incognito should be excluded from?

## Implementation checklist (once the questions above are settled)

- [ ] Add an `IncognitoSession` owner that vends and retains the shared
      `WKWebsiteDataStore.nonPersistent()` and tracks live incognito tab count.
- [ ] Add `dataStore:` (or `incognito:`) to `WebView.createWebView` and set
      `config.websiteDataStore` accordingly.
- [ ] Make `AuthChallenge.submit` use `.forSession` persistence for ephemeral tabs.
- [ ] Exclude incognito tabs from tab/session restore and from any history recording.
- [ ] Add a visual marker for incognito tabs.
- [ ] Confirm ad blocking (both tiers) still applies to incognito tabs.
