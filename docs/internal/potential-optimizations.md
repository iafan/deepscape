# Potential Optimizations

Redundant code patterns identified across the codebase — places where logic is duplicated
across branches or functions and could be collapsed into a single code path.

## 1. TabViewStore: `findNext` and `findPrevious` are near-identical

**File:** `TabViewStore.swift`, lines 290–330

These two functions are structurally identical. Both guard on `!query.isEmpty`, extract `tabID`,
switch on `tab.app`, and in the `.browser, .plugin` case evaluate JS with an identical result-parsing
callback. In the `.terminal` case both call `sendBindingAction`. The only differences are:

- JS function: `__dsFindNext()` vs `__dsFindPrev()`
- Terminal action: `"navigate_search:next"` vs `"navigate_search:previous"`

**Fix:** Extract a single `navigateSearch(for:query:direction:)` method parameterized by direction,
eliminating ~20 lines of duplicated code.

## 2. TabViewStore: JS result-parsing closure copy-pasted 3 times

**File:** `TabViewStore.swift`, lines 276–283, 297–304, 318–325

The `evaluateJavaScript` callback in `updateSearchQuery`, `findNext`, and `findPrevious` contains
the exact same 7-line closure: parse `total`/`selected` from the result dictionary, update
`searchStates[tabID]`, and call `emitMatchInfo(for:)`.

**Fix:** Extract a `handleFindResult(_:for:)` method. All three call sites become one-liners
passing the method as the completion handler.

## 3. TabViewStore: `reloadView` handles `.browser` and `.plugin` separately

**File:** `TabViewStore.swift`, lines 68–86

The `.browser` case (lines 70–73) and `.plugin` case (lines 82–85) execute identical logic:
get coordinator + webView, call `webView.reload()`, and log a debug message. The only
difference is the word "browser" vs "plugin" in the log string. Every other function in
this file already combines them as `case .browser, .plugin:`.

**Fix:** Combine into `case .browser, .plugin:` and use `tab.app` in the debug message to
distinguish, consistent with the rest of the file.

## 4. WindowController: `toggleZoom` duplicates animate/non-animate block

**File:** `WindowController.swift`, lines 511–549

Both the "unzoom" branch (lines 518–525) and the "zoom" branch (lines 540–547) contain
identical animate-vs-non-animate logic. The only difference is the target frame variable
(`savedFrame` vs `expandedFrame`).

**Fix:** Compute `targetFrame` and the debug message in each branch, then do the animate/non-animate
dispatch once at the end of the function:

```swift
if animate {
    NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.25
        window.animator().setFrame(targetFrame, display: true)
    }
} else {
    window.setFrame(targetFrame, display: true)
}
```

## 5. WindowController: toolbar-hidden logic duplicated in `toggleToolbar` and `apply`

**File:** `WindowController.swift`, lines 156–162 and 574–580

Both `toggleToolbar(_:)` and `apply(_:)` contain the same if/else block:

```swift
if toolbarHidden {
    window.toolbar?.isVisible = false
    window.titlebarAppearsTransparent = true
    window.styleMask.insert(.fullSizeContentView)
} else {
    applyToolbarStyle()
}
```

The only difference is optional chaining (`window?.` in `apply` vs `window.` in `toggleToolbar`).

**Fix:** Extract a `applyToolbarHiddenState()` method that contains the if/else and call it
from both sites.

## 6. WindowController: traffic lights toggle loop appears 3 times

**File:** `WindowController.swift`, lines 169–171, 193–195, and 586–588

The same loop over `[.closeButton, .miniaturizeButton, .zoomButton]` calling
`standardWindowButton(buttonType)?.isHidden = ...` is repeated in `toggleToolbar`,
`toggleTrafficLights`, and `apply(_:)`.

**Fix:** Extract a `setTrafficLightsHidden(_:)` method:

```swift
private func setTrafficLightsHidden(_ hidden: Bool) {
    for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
        window?.standardWindowButton(buttonType)?.isHidden = hidden
    }
}
```

## 7. WindowController: `applyTabsDiff` Phase 1 and Phase 2 construct Tab identically

**File:** `WindowController.swift`, lines 397–410 and 415–428

Both phases construct a `Tab(...)` with identical field mappings from `tabConfigs[i]`. The only
differences are: (a) which `id` is used (`oldTab.id` from key lookup vs `oldTabs[i].id` from
index fallback), and (b) which `configKey` is used. Phase 3 (lines 432–443) is genuinely
different because it omits `id:` (generating a new UUID).

**Fix:** Extract a local closure:

```swift
let makeTab = { (id: UUID, i: Int, key: String) -> Tab in
    Tab(id: id, title: tabConfigs[i].title, app: tabConfigs[i].app ?? .browser, ...)
}
```

Phase 1 becomes `result[i] = makeTab(oldTab.id, i, key)` and Phase 2 becomes
`result[i] = makeTab(oldTabs[i].id, i, newKeys[i])`.

## 8. DeepscapeApp: same `guard let controller` duplicated 8 times

**File:** `DeepscapeApp.swift`, lines 146–196

Every menu command handler (Zoom In, Zoom Out, Actual Size, Find, Find Next, Find Previous,
Use Selection for Find, Toggle Window Zoom) repeats the same guard:

```swift
guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
```

This exact line appears 8 times.

**Fix:** Extract a helper:

```swift
private func withKeyWindowController(_ body: (WindowController) -> Void) {
    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
    body(controller)
}
```

Each button body becomes a one-liner, e.g.:
`withKeyWindowController { $0.zoomCommand = ZoomCommand(kind: .zoomIn) }`

## 9. PluginManager: ~15 lines of identical instance-spawn logic in two functions

**File:** `PluginManager.swift`, lines 122–152 (`acquireInstance`) and 438–465 (`restartInstance`)

Both functions perform the exact same sequence: allocate port, generate token, launch process,
store `ManagedInstance`, call `readStdout`, set `terminationHandler` (identical closure),
call `waitForReady`, call `startWatchingBinary`. The only post-spawn difference is that
`restartInstance` additionally calls `notifyTabsOfRestart`.

**Fix:** Extract a `spawnInstance(key:registration:projectDir:) async throws -> URL` method
that encapsulates the shared sequence. Both callers invoke it; `restartInstance` adds the
notification call afterward.

## 10. PluginManager: override-lookup pattern duplicated in two public methods

**File:** `PluginManager.swift`, lines 89–92 and 163–165

Both `acquireInstance` and `resolveBaseURL` contain the same pattern:

```swift
if let override = appOverrides?[appName], let url = URL(string: override.url) {
    return url
}
```

**Fix:** Extract a `overrideURL(appName:appOverrides:) -> URL?` helper. Minor deduplication
but centralizes override resolution so future changes (validation, logging) happen in one place.

## 11. ConfigSyncManager: `loadConfig` + `applyDefaultWindowFrame` duplicated in two branches

**File:** `ConfigSyncManager.swift`, lines 191–207

In `syncDirectoryDiff`, both the "changed file" branch and the "new file" branch contain the
same 3-line block:

```swift
if var config = loadConfig(at: fullPath) {
    applyDefaultWindowFrame(to: &config)
    changedPaths.append(...)  // or newPaths.append(...)
}
```

The only difference is which array the result is appended to.

**Fix:** Determine the target array first, then do the load once:

```swift
if isNew || isChanged {
    if var config = loadConfig(at: fullPath) {
        applyDefaultWindowFrame(to: &config)
        (isNew ? &newPaths : &changedPaths).append((config: config, configPath: fullPath))
    }
}
```

## 12. TabBar: two near-identical Capsule branches

**File:** `TabBar.swift`, lines 91–101

The highlight-color and fallback branches build a `Capsule()` with the same
`.matchedGeometryEffect` and `.animation` modifiers. They differ only in fill/blend mode:

```swift
// highlight path:     .fill(highlightColor).opacity(0.7)
// fallback path:      .fill(.white).blendMode(.softLight)
```

**Fix:** Use a single `Capsule()` with a `Group` or `@ViewBuilder` that conditionally applies
the fill style, sharing the common modifiers.

## 13. TerminalApp: config-loading sequence duplicated in `init` and `reloadConfig`

**File:** `TerminalApp.swift`, lines 34–41 and 167–174

Both `init` and `reloadConfig` perform the exact same 5-line sequence:

```swift
guard let cfg = ghostty_config_new() else { ... }
ghostty_config_load_default_files(cfg)
ghostty_config_load_recursive_files(cfg)
Self.configPath.withCString { ghostty_config_load_file(cfg, $0) }
ghostty_config_finalize(cfg)
```

**Fix:** Extract a `static func loadConfig() -> ghostty_config_t?` that performs all four calls
and returns the config (or nil). Both `init` and `reloadConfig` call it.

## 14. TerminalApp: `Unmanaged<TerminalContainer>` unwrap repeated 5 times in `action_cb`

**File:** `TerminalApp.swift`, lines 66, 79, 86, 95, 104

Every case in the `action_cb` switch contains an identical line inside its
`DispatchQueue.main.async` block:

```swift
let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
```

**Fix:** Restructure to use a single `DispatchQueue.main.async` that unwraps the container
once, then switches on the action tag. Data extraction (e.g., `String(cString:)`) that must
happen on the callback thread stays outside the async block; the container unwrap + callback
invocation is unified inside it.

## 15. TerminalApp: `SEARCH_TOTAL` and `SEARCH_SELECTED` cases are near-identical

**File:** `TerminalApp.swift`, lines 91–107

Both cases read a field from the action union, convert it to `Int?` with the same
`>= 0` check, then dispatch to the container's callback. They differ only in:

- Field: `search_total.total` vs `search_selected.selected`
- Callback: `onSearchTotal` vs `onSearchSelected`

**Fix:** Minor — would be naturally resolved by item 14 (single async block). Otherwise,
these could share a local helper, but the benefit is marginal.

## 16. WindowManager: `createBrowserWindow` and `createTerminalWindow` are identical patterns

**File:** `WindowManager.swift`, lines 90–100

Both methods follow the exact same 3-line pattern: create a `WindowConfig` with a single tab,
call `createWindow`, and `NSApp.activate`. They differ only in the tab config.

**Fix:** Extract a `createAndActivate(tab:)` helper:

```swift
private func createAndActivate(tab: WindowConfig.Tab) {
    createWindow(config: WindowConfig(tabs: [tab]))
    NSApp.activate(ignoringOtherApps: true)
}
```

## 17. WindowConfig: `parseURL` has an unreachable force-unwrap fallback

**File:** `WindowConfig.swift`, lines 145–153

```swift
static func parseURL(_ string: String) -> URL {
    if let parsed = URL(string: string) {       // attempt 1
        return parsed
    } else if let encoded = ...,
              let parsed = URL(string: encoded) {
        return parsed
    }
    return URL(string: string)!                  // attempt 3: same as attempt 1, force-unwrapped
}
```

The final `URL(string: string)!` repeats the exact call that already returned `nil` in attempt 1.
If we reach line 152, it will always crash. This is dead code masquerading as a fallback.

**Fix:** Either return a known-safe fallback (`URL(string: "about:blank")!`), make the method
return `URL?`, or — if crashing is intentional — add a `fatalError` with a descriptive message
instead of the misleading force-unwrap.
