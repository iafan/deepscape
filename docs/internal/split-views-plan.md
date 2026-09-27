# Split Views — Implementation Plan

Status: **in progress**. This document is the source of truth for the split-views
feature. Update it as decisions change or phases complete.

## Goal

Let a window's content be **arbitrarily tiled** into panes, split horizontally or
vertically, with **any app type** in any pane (browser, terminal, plugin). Splits
are authorable in JSON config **and** creatable interactively. Each pane is a
self-contained "mini-window": it has **its own always-visible (hideable) tab bar**
and its own set of tabs — exactly like placing several independent Deepscape
windows side by side.

## Mental model

Think of today's window content — a tab bar plus the selected tab's surface — as
one reusable unit. A split window is a **recursive tiling of these units**.

```
Window content = root Pane

Pane =
  ├─ split(orientation, [Pane], ratios)     ← divides space between child panes
  └─ tabgroup(tabs, selected, chrome)        ← a "mini-window": tab bar + surface
```

- The **tiling unit is the tab group**, not a bare surface. Splitting subdivides
  screen space *between tab groups*.
- A **tab** still maps 1:1 to a single surface (browser/terminal/plugin), exactly
  as today. A tab group holds many tabs and shows one at a time.
- Today's ordinary window = a root Pane that is a single `tabgroup`. This is the
  backward-compatible base case: nothing about existing configs changes.

## Key decisions

These are settled unless this doc says otherwise.

1. **Tiling unit = tab group.** Because each tab is still one surface, `TabViewStore`
   stays keyed by `tab.id`; it just owns the tabs of *all* panes in the window. No
   "multiple surfaces per tab" problem, no leaf-descriptor refactor needed.

2. **`horizontal` = side by side; `vertical` = stacked.** Defined by *arrangement*,
   not divider orientation. `ratios` divide width (horizontal) or height (vertical).

   ```
   "orientation": "horizontal"      "orientation": "vertical"
   ┌────────┬────────┐              ┌─────────────────┐
   │        │        │              │        A        │
   │   A    │   B    │              ├─────────────────┤
   │        │        │              │        B        │
   └────────┴────────┘              └─────────────────┘
    ratios split WIDTH               ratios split HEIGHT
   ```

3. **Divider drags are ephemeral.** A live resize updates in-memory ratios only;
   it is never written back to JSON. On config reload, ratios come from config
   (or equal split when omitted). Same category as zoom/find/focus state.

4. **Unified pane node.** *(Updated — this decision originally forbade splitting
   inside a tab.)* Everything that fills a rectangle is one recursive `PaneNode`:
   a `.surface` leaf (one app view), a `.split`, or a `.group` (tab bar). A `Tab`
   now *contains* a `PaneNode` (`Tab.pane`): normally `.surface`, but `.split` once
   the tab is subdivided — so a split can live inside a single tab, with each
   sub-pane a full tab group. The surface fields moved off `Tab` onto a `Surface`
   value (the `.surface` leaf). See `Surface.swift`, `Tab.swift`, and
   `WindowController.splitTab(id:in:orientation:)`. In-tab splits are runtime-only
   (not yet expressible in config), matching interactive window-level splits.

5. **Per-pane tab bars, always visible, using the existing `TabBar` component.**
   Each tab group renders its own tab bar as an in-content strip at its top,
   hideable per pane via `toolbarHidden`. The NSWindow titlebar keeps only the
   traffic lights and the drag strip (one native titlebar per window; all tab
   bars are in-content). See "Toolbar / titlebar integration" below.

6. **Config schema is additive and recursive.** Top-level `tabs` array continues
   to mean "a single root tab group." A new top-level `split` describes a tree.
   Fully backward compatible.

7. **Session preservation recurses.** The existing id/content matching that keeps
   terminal scrollback and scroll position across reloads is extended to walk the
   pane tree.

8. **Interactive new pane → `.new` StartPane.** Splitting creates a new empty tab
   group whose first tab is `.new`, reusing the existing Browser/Terminal chooser.

## Config schema

> **Note:** the schema has since been unified into a single `root` node with an
> explicit `type` (`surface` / `split` / `group`) and a `children` array — see
> [configuration-files.md](../configuration-files.md). The prose below is the
> original plan; it predates that clean break.

A **node** is an object with a `type` that is exactly one of:

- `{ "type": "surface", "kind": …, "url": …, … }`
- `{ "type": "split", "orientation": "horizontal"|"vertical", "ratios": [Double]?, "children": [Node] }`
- `{ "type": "group", "selected": Int?, "toolbar…"?, "children": [Node] }`

The window config's `root` is a single node. A `split`'s `children` are tiled
panes; a `group`'s `children` are its tabs (each child's `title` is the tab
label), so a tab can nest a group or split to any depth.

Window-level keys (`window`, `alwaysOnTop`, `focusable`, `trafficLightsHidden`,
`apps`, and the *default* `toolbarStyle`/`toolbarHidden`) stay at the top level.
A group may override `toolbar…` for itself.

### Example — terminal group beside a nested split, one group with two tabs

```json
{
  "root": {
    "type": "split",
    "orientation": "horizontal",
    "ratios": [0.5, 0.5],
    "children": [
      { "type": "group", "children": [
          { "type": "surface", "kind": "terminal" },
          { "type": "surface", "title": "Docs", "kind": "preview", "args": { "file": "../README.md" } }
      ] },
      { "type": "split",
        "orientation": "vertical",
        "children": [
          { "type": "group", "children": [ { "type": "surface", "url": "http://localhost:3000" } ] },
          { "type": "group", "children": [ { "type": "surface", "kind": "terminal" } ] }
        ]
      }
    ]
  }
}
```

### Single-group base case

```json
{ "root": { "type": "group", "children": [ { "type": "surface", "url": "https://example.com" }, { "type": "surface", "kind": "terminal" } ] } }
```

## Architecture

- **Model** (`WindowConfig.swift` / new `Pane.swift`): a `Pane` enum
  (`.split` / `.tabGroup`) plus a `PaneConfig` decodable that parses the schema
  above. `resolveTabURLs` recurses into every tab group.
- **Window state** (`WindowController`): owns a `rootPane` tree instead of a flat
  `tabs`/`selectedTabID`. Compatibility accessors expose the *active* tab group's
  `tabs`/`selectedTabID` so existing call sites (add/close/reload/edit tab,
  navigation) operate on the focused pane. An **active tab-group id** tracks which
  pane is focused.
- **View** (`ContentView` + new `PaneView` / `SplitContainerView`): renders the
  `rootPane` recursively. `.split` → `NSSplitView` of child `PaneView`s;
  `.tabGroup` → `TabBar` strip + `TabContentContainerView`. `TabViewStore` remains
  one-per-window and holds every tab's surface across all panes.
- **Surface store** (`TabViewStore`): essentially unchanged; `removeAll(except:)`
  is fed the union of tab ids across all panes.
- **Command routing**: find / zoom / reload / notification-suppression target the
  **active tab group's** selected tab.

### Toolbar / titlebar integration

There is one native titlebar per `NSWindow`, but potentially many tab bars. So:

- The NSWindow titlebar shows **only** traffic lights + the drag strip.
- Every tab group renders the existing `TabBar` component as an **in-content
  strip** at the top of its region, honoring per-pane `toolbarStyle` /
  `toolbarHidden`.
- Single-pane windows keep today's look by rendering the one tab bar at the very
  top of the content, flush under the titlebar region.

Open sub-question (resolve during Phase 1): whether the top-left pane's tab bar
should visually merge into the titlebar band to pixel-match today's single-window
appearance, or whether a thin uniform in-content strip for *all* panes is
acceptable. Leaning toward the uniform in-content strip for simplicity.

## Phases

Each phase compiles and ships. Recompile after every change (project rule).

- **Phase 0 — Model & schema (additive, no behavior change).** ✅ done
  Added `Pane.swift` (`PaneConfig` = `.split` / `.tabGroup`, `PaneOrientation`,
  `allTabs`, `mappingTabs`). `WindowConfig` gained a top-level `split` field and a
  `rootPane` accessor; legacy `tabs` wraps into a single root tab group.
  `resolveTabURLs` refactored to a reusable `resolveTabConfig` applied across the
  whole tree. `TabConfig` is now `Equatable`. Tests in
  `DeepscapeTests/PaneConfigTests.swift` (6, passing). No rendering change yet.

- **Phase 1+2 — JSON-declared splits via a parallel render path.** ✅ done
  Chosen strategy: instead of first refactoring the single-pane window onto the
  new machinery (risky — changes every window's look), splits render through a
  **separate path** that leaves the legacy single-tab-group code untouched. When a
  config has a top-level `split`, `WindowController.rootPane` holds a live
  `PaneNode` tree and `ContentView` renders `PaneTreeView`; otherwise the existing
  flat-tab UI runs exactly as before.
  - `TabGroup.swift` — runtime models: `TabGroup` (ObservableObject: tabs +
    selection + per-pane chrome), `PaneNode` (`.split`/`.group`), `SplitNode`
    (ObservableObject, ephemeral `ratios`), `PaneBuilder` (config → tree).
  - `PaneTreeView.swift` — recursive renderer: `RatioSplitView` (GeometryReader
    layout sized by ratios, with **draggable ephemeral dividers** — Phase 3 drag
    landed early) and `PaneView` (per-pane in-content `TabBar` + surface +
    `.new`/blank-browser StartPane choosers).
  - `WindowController.applySplit` rebuilds the tree only when the split config
    actually changes (`SplitConfig: Equatable`), so unrelated live-reload edits
    don't destroy pane surfaces. `TabViewStore` stays one-per-window; ContentView
    prunes surfaces to the union of pane tab ids on rebuild.
  - Demo: `examples/split-demo/split.json`.
  - Pane tab bars are identical to the window tab bar: right-click tab menu
    (Reload/Edit/Style/Close) and background New-Tab menu are group-scoped in
    `WindowController+PaneTabMenu.swift`.
  - **Shared to prevent drift:** `TabStripView.swift` is the single component that
    configures `TabBar` (items, colors, active-highlight, notification outlines,
    inactive dimming, click/right-click wiring). Both the window tab bar
    (ContentView) and pane tab bars (PaneView) render it. The tab-bar/content
    color-scheme rules live once in `AppSettings.toolbarColorScheme(forSelectedTab:)`
    / `contentColorScheme(forSelectedTab:)`, used by both paths.
  - **Not yet:** window-level find/zoom/reload/leader keys still target only the
    legacy path; a config reload rebuilds the whole tree (no per-pane session
    reconciliation).

- **Phase 2.5 — Unification (single render/state/operations path).** ✅ done
  Collapsed the legacy single-window path and the split path onto one set of
  primitives, so the two implementations can't drift.
  - `WindowController` now **always** holds a `rootPane`; a non-split window is a
    single `.group(rootGroup)` where `rootGroup` is a stable `TabGroup` (config
    reloads reconcile its tabs in place via `applyTabsDiff`). `tabs` /
    `selectedTabID` / `accentedTabIndex` became **computed proxies to the active
    group**; `activeGroup` / `allTabs` added. The controller forwards every live
    group's `objectWillChange` (`observeGroups`) so existing `.onChange(of:
    windowController.tabs/selectedTabID)` observers still fire against the proxies.
  - **One set of tab operations + one context menu:** `WindowController+TabContextMenu`
    is now thin forwarders to the group-scoped implementations in
    `WindowController+PaneTabMenu` (acting on `activeGroup`); the only
    window-specific behavior left is closing the window when its last tab closes.
    The toolbar menu builds via `buildPaneTabMenu`. `PluginManager` uses `allTabs`.
  - **One content renderer:** `ContentView.normalBody` renders `PaneView(group:
    rootGroup, showTabBar: false)` for content (start panes, surface container all
    live in `PaneView`), while still drawing the tab bar in the titlebar via the
    shared `TabStripView`. `splitBody` renders `PaneTreeView`. The two bodies now
    differ only in window-chrome placement (titlebar vs. none), not in tab/content
    logic. Store sync + notification callbacks unified into `syncStore()` /
    `configureStoreCallbacks()` used by both.
  - Verified: normal window is visually unchanged (titlebar tabs + terminal);
    split renders per-pane tabs for all app types; test suite passes.
  - Note: the floating "New Tab" pill seen over a blank window is macOS's **native
    window-tabbing** accessory, unrelated to this feature.

- **Phase 3a — Pane navigation (panes navigate like windows).** ✅ done
  Keyboard navigation now treats every leaf pane as a window-equivalent target, so
  leader+arrows / `[` / `]` move across the grid of panes spanning all windows as
  if they were independent windows.
  - Each pane reports its on-screen frame via `PaneFrameReporter` (an
    `NSViewRepresentable` background in `PaneView`) into `TabGroup.screenFrame`.
  - `LeaderKeyManager.PaneTarget` / `paneTargets()` / `currentPaneTarget()` enumerate
    panes with their screen frames; `focusPaneTarget` raises the window, sets the
    controller's `activeGroupID`, and focuses the pane's surface
    (`WindowController.activatePane`).
  - Spatial nav (`navigateToPane`) and sequential nav (`cyclePane`) run the existing
    geometry over pane frames instead of window frames; the virtual navigation
    cursor works across panes.
  - Highlight: the key window keeps its window border, and a **pane border** panel
    (`showPaneHighlight`) is drawn around the active pane — but only when the window
    actually has multiple panes, so single-pane windows look unchanged.
  - Note: `\` toggle-to-previous is still window-level (not pane-level) for now.

- **Phase 3b — Active-pane command routing + session preservation.** ✅ done
  - **Unified command handling:** ContentView's find/zoom/reload/notification
    `onChange` handlers, the find bar (`findBarOverlay`), and the event monitors
    moved onto a shared `body` wrapper applied to both layouts (`normalContent` /
    `splitContent` are now visuals only). They all target `selectedTab` = the active
    pane's selected tab, so find/zoom/⌘R work in split panes.
  - **Focus-follows-click:** a `.leftMouseDown` monitor sets `activeGroupID` to the
    pane under the click (pane `frameInWindow` and `event.locationInWindow` share the
    window's base coordinates); clicking a pane's tab also activates it. Both resolve the
    pane through `WindowController.pane(at:)`.
  - **Focus-follows-responder:** `DeepscapeWindow.makeFirstResponder` reports every
    first-responder change to `WindowController.firstResponderDidChange`, which marks the
    pane holding the new responder active (without refocusing it), so keyboard focus that
    lands in another pane — Tab off a page's last element — moves the highlight too.
  - **Active-tab highlight scoped to the active pane:** `PaneView` passes
    `isWindowFocused && isActivePane` to `TabStripView`, so only the active pane
    shows the focused highlight — a split reads like several independent windows.
  - **Per-pane reconciliation:** `applySplit` reconciles in place when the new split
    has the same structure (`structureMatches` → `reconcilePane`), so editing a tab
    or adding/removing tabs within a pane preserves every pane's live surfaces
    (terminal scrollback); only a structural change (add/remove/reorder panes)
    rebuilds. `applyTabsDiff` refactored into a group-scoped `reconcileTabs`.
  - Not done: `\` toggle-to-previous is still window-level (see below).

- **Phase 4 — Interactive split/close + per-pane tab management, `\` toggle.** ✅ done
  - Runtime tree mutation: `SplitNode.children` is now a `@Published var` with
    ratio-aware `insertChild(after:)` / `removeChild(at:)`.
  - `WindowController.splitGroup(_:orientation:)` / `closeGroup(_:)` (with
    `splitActiveGroup` / `closeActiveGroup` forwarders): splitting adds a sibling when
    the parent split shares the orientation (natural tiling), else nests; the new
    pane is a `.new` tab group that shows the Browser/Terminal StartPane chooser.
    Closing gives space back to neighbors, collapses a one-child split, focuses a
    neighbor, and destroys the closed pane's surfaces. Interactive changes clear
    `appliedSplit` (not written back to JSON). Helpers: `findParentSplit`,
    `replaceNode`.
  - Leader keys: `|` (Shift+`\`) split side-by-side (horizontal), `-` split stacked
    (vertical), `x` close pane. `\` toggle-to-previous is now **pane-level**
    (`toggleToPreviousPane`, tracked via `recordActivePane` on keyboard nav and
    window key changes; falls back to window toggle).
  - Menus: Split Horizontally / Split Vertically / Close Pane in both the pane
    background right-click menu (`paneLayoutMenuItems`) and the window toolbar menu;
    Close Pane disabled when only one pane.
  - Docs: `docs/keyboard-shortcuts.md` updated.

- **Phase 5 — User-facing docs.** ✅ done
  - `configuration-files.md` — new `### split` section (schema, orientation figure,
    nested example, cross-links).
  - `user-interface.md` — new "Split Panes" section (create/close, resize, navigate).
  - `skill.md` — new "Split Views (Panes)" section for agents; frontmatter
    description + Quick Checklist mention panes.
  - `keyboard-shortcuts.md` — split/close/toggle bindings (done in Phase 4).

**Feature complete.** Remaining nice-to-haves (not planned): focus-follows mouse
click into a pane's *content surface* isn't tracked in the `⌫` toggle history
(only keyboard nav + window focus changes are); mixed-theme splits use the global
theme color for the divider gap.

## Risks / watch-list

- **Focus & first responder** across multiple native surfaces (terminals,
  webviews) in nested `NSSplitView`s — the trickiest area; validate early in
  Phase 3.
- **Config reconciliation** of the pane tree without destroying live surfaces
  (terminal scrollback) on unrelated edits — extend the existing key/content
  diff carefully.
- **Titlebar visual parity** for the single-pane case (Phase 1 sub-question).
- **DeepscapePreview target** membership for any new previewable views (project
  rule: add to `membershipExceptions`).

## Docs to update (Phase 5)

- `docs/configuration-files.md` — `split` / tab-group schema + orientation figure.
- `docs/skill.md` — authoring guidance + examples (agent-facing contract).
- `docs/keyboard-shortcuts.md` — split/close leader keys.
- `docs/user-interface.md` — interactive split via context menu, per-pane tab bars.
