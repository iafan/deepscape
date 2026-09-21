# Showing Per-Surface Media State on Tabs — Implementation Plan

Status: **complete**. Kept as the reference for how the shipped system works.

Deviations from the plan below, as actually built:

- **Assertion (phase 4)** — the store drives `SleepInhibitor` directly (a private
  `syncSleepAssertion()` called from `set`/`clear`) instead of a separate subscribing adapter.
  Simpler lifecycle; the store depends on `SleepInhibitor`. Same effect: the assertion is a
  pure function of the store's capture subset.
- **Icon field (phase 5)** — `TabBar.Item.trailingSymbolNames: [String]` (SF Symbols), not
  `trailingImageNames`.
- **No unit tests** were added for the store (phase 2); its methods are still pure/testable.
- **Tooltip** naming the state (open question) was not implemented.

## Goal

Each browser surface can be using the microphone, the camera, and/or playing audio.
Surface these three live states as small icons on the surface's own tab, and — like the
notification/attention ring — on every ancestor (group/split) tab up the chain, so a
collapsed group shows what its hidden children are doing. The same state also drives the
display-sleep assertion (mic/camera only), replacing the standalone observation that
`CaptureSleepObserver` does today, so the tabs and the assertion can never disagree.

## The three states

| State | Source | Icon (SF Symbol) | Drives sleep assertion? |
|-------|--------|------------------|-------------------------|
| Microphone capture | `WKWebView.microphoneCaptureState` (public KVO) | `mic.fill` | **Yes** |
| Camera capture | `WKWebView.cameraCaptureState` (public KVO) | `video.fill` | **Yes** |
| Playing audio | `WKWebView._isPlayingAudio` (private SPI, KVO) | `speaker.wave.2.fill` | **No** (icon only) |

"Capture" (mic/camera) means an in-progress call: it keeps the screen awake for the whole
call regardless of tab visibility — the existing behavior. "Playing audio" is the broad
"this tab is making sound" signal (audio elements, video, WebAudio, games), used only to
light an icon — background audio must **not** keep the display awake (you don't need the
screen on for music). The
existing `MediaWakeBridge` video-playback path (keep screen awake while *watching* unmuted
video) is a separate concern and stays as-is.

## Architecture

Mirror the attention pattern (`EventBus` + `TabStripView.hasNotification`): one central
observable store is the single source of truth; the tab strip reads it at render time; a
group tab's effective state is **computed on read** by unioning its descendants. Nothing is
denormalized onto parents.

### Single source of truth — `SurfaceMediaStateStore`

```swift
struct SurfaceMediaState: Equatable {
    var microphone   = false
    var camera       = false
    var playingAudio = false
    var isActive: Bool { microphone || camera || playingAudio }
    var isCapturing: Bool { microphone || camera }   // feeds the sleep assertion
}

final class SurfaceMediaStateStore: ObservableObject {
    static let shared = SurfaceMediaStateStore()
    @Published private(set) var states: [UUID: SurfaceMediaState] = [:]  // keyed by surfaceID
    func set(_ state: SurfaceMediaState, surfaceID: UUID)  // stores if active, removes if not
    func clear(surfaceID: UUID)
    func state(for surfaceID: UUID?) -> SurfaceMediaState
    var anyCapturing: Bool { states.values.contains(where: \.isCapturing) }
}
```

- **Keyed by surfaceID, not tabID.** Capture/audio belong to the web view and must follow a
  surface as it moves between tabs/windows. (Attention keys by tabID for historical reasons;
  this state is genuinely a surface property.)
- **Only active surfaces are stored** — an entry exists iff `isActive`; absent == idle. The
  map stays tiny (normally empty).
- **Multiple concurrent capturers are supported for free** — independent web views each write
  their own entry.

### The feeder — `SurfaceMediaObserver` (renamed from `CaptureSleepObserver`)

One per web view. Observes all three keys and writes a `SurfaceMediaState` into the store:

- `microphoneCaptureState` / `cameraCaptureState` — Swift key-path KVO (as today).
- `_isPlayingAudio` — string KVO (`addObserver(forKeyPath:"_isPlayingAudio")`, read via
  `value(forKey:)`), because the private property has no Swift key path.

It needs the surfaceID (today's observer uses an opaque coordinator id), so it is created
where the surfaceID is known — `TabViewStore.wireBrowserCoordinator` and `buildPopup` — and
stored on the coordinator for teardown. On `invalidate()`/`deinit` it clears its store entry.

### The sleep assertion becomes *derived*

`SleepInhibitor` no longer receives capture pushes from the observer. Instead one small
adapter subscribes to the store and maps `anyCapturing` → a single `SleepInhibitor` reason
(`"capture"`). The `MediaWakeBridge` video reason is unchanged. Result: the assertion, the
leaf tab icons, and the ancestor icons are all pure functions of the one set of active
surfaces.

### Teardown

`SurfaceRegistry.removeView` calls `SurfaceMediaStateStore.clear(surfaceID:)` (recomputing the
assertion via the adapter), replacing today's direct `captureSleepObserver?.invalidate()`
plumbing (the observer still stops its KVO).

### UI

- **`TabBar.Item`** gains `trailingImageNames: [String] = []` (SF Symbols), rendered as small
  badges on the trailing side (before the close button) so they don't collide with the
  leading privacy badge. Reuses the existing image-badge rendering.
- **`TabStripView`** observes `SurfaceMediaStateStore.shared` and builds each tab's icon list
  from the union of its own surface's state and its descendants' — the same
  `tab.pane.allGroups` walk `hasNotification` uses. Map: mic→`mic.fill`, camera→`video.fill`,
  audio→`speaker.wave.2.fill`.
- Previewability: keep `TabBar` dumb (it just renders the icon names it's handed). The
  surface→state mapping lives in `TabStripView`.

## Phases

1. **Verify `_isPlayingAudio` (do this first).** Add temporary `sessionLog` KVO instrumentation
   on `_isPlayingAudio` to a web view and confirm it fires true/false as a YouTube/audio tab
   plays and pauses. If the SPI is unreliable, fall back to extending `MediaWakeBridge`'s
   injected JS to report audible media (`<audio>`/`<video>` playing, unmuted, `volume > 0`).
   Decide the audio source before building the store around it.
2. **`SurfaceMediaStateStore`** — the model + store, with unit-testable `set`/`clear`/`state`/
   `anyCapturing`.
3. **`SurfaceMediaObserver`** — rename/broaden `CaptureSleepObserver`; write all three states
   into the store; create it with the surfaceID at registration; wire teardown.
4. **Derive the assertion** — adapter subscribing to the store → `SleepInhibitor`; remove the
   observer's direct inhibitor calls.
5. **`TabBar.Item` multi-icon** — add trailing image names + rendering (dumb component,
   previewable in DeepscapePreview).
6. **`TabStripView` wiring** — observe the store, compute per-tab + ancestor icon lists.
7. **Docs** — a short user-facing note in `docs/user-interface.md` (tab icons for mic/camera/
   audio), and update the "Keeping the Screen Awake" section to point at the shared state.

## Open questions

- Icon order and whether to show a tooltip naming the state.
- Whether a muted-but-live mic (`.muted`) shows a distinct icon (e.g. `mic.slash`) or the same
  `mic.fill`. Initial: same icon — a live mic is a live mic.
- Plugin/app surfaces are WKWebView-backed too, so they get the observer and icons on the same
  footing as browser tabs (attached in `attachMediaObserver`, called from both
  `wireBrowserCoordinator` and the `.plugin` case). Terminals have no web view and are unaffected.
