# Suggested Improvements

Separation of concerns issues identified in the codebase.

## 1. ToolbarMenuManager mixes state management with NSWindow manipulation

`ToolbarMenuManager` holds UI state (`alwaysOnTop`, `compactToolbar`, etc.) but also directly manipulates `NSWindow` properties like `window.level`, `window.toolbarStyle`, `window.styleMask` in toggle methods and `apply()`.

**Files:** `ToolbarMenuManager.swift`

**Better approach:** Extract window manipulation into a `WindowStateApplier` that takes desired state and applies it to an NSWindow. Keep `ToolbarMenuManager` focused on state and menu interactions.

## 2. ConfigSyncManager reaches into ToolbarMenuManager's static registry

`ConfigSyncManager` directly accesses `ToolbarMenuManager.allManagers` in multiple places to find windows by config path, find blank windows, and close windows. This couples config syncing to an internal implementation detail.

**Files:** `ConfigSyncManager.swift`, `ToolbarMenuManager.swift`

**Better approach:** Create a `WindowRegistry` service with methods like `findByConfigPath()`, `findBlank()`, etc. Both managers interact through this registry rather than one reaching into the other's internals.

## 3. Inconsistent default value sources

`compactToolbar` default is defined in `SettingsView` via `@AppStorage` and independently read in `ToolbarMenuManager` via `UserDefaults.standard.bool()`. Window geometry defaults are defined in `SettingsView` and separately constructed in `ConfigSyncManager.defaultWindowConfig`. If a default value changes, multiple files need updating.

**Files:** `SettingsView.swift`, `ToolbarMenuManager.swift`, `ConfigSyncManager.swift`

**Better approach:** Create a central `AppDefaults` that defines all keys and default values in one place. Have `SettingsView`, `ToolbarMenuManager`, and `ConfigSyncManager` all read from it.

## 4. WindowAccessor triggers configuration logic from UI lifecycle

`WindowAccessor` (a UI component) calls `ConfigSyncManager.shared.claimNextPendingConfig()` and decides whether to apply a pending config or the default. This places config orchestration logic in the UI layer.

**Files:** `WindowAccessor.swift`, `ConfigSyncManager.swift`

**Better approach:** Have `WindowAccessor` simply notify when a window is ready (e.g. via a callback), and let the config layer decide what to apply.

## 5. Window geometry calculation inlined in apply()

`ToolbarMenuManager.apply()` resolves `DimensionValue` objects to screen coordinates inline, mixed with tab setup, toolbar visibility, and traffic light logic.

**Files:** `ToolbarMenuManager.swift`, `WindowConfig.swift`

**Better approach:** Extract frame resolution into a method on `WindowConfig.WindowFrame` (e.g. `resolve(for screen: NSScreen) -> NSRect`) so geometry calculation is self-contained and testable independently.

## 6. Event monitoring coupled to menu manager

`ToolbarMenuManager.install()` sets up an `NSEvent.addLocalMonitorForEvents` to detect right-clicks in the title bar area. This window-level event handling is mixed into the menu/state manager.

**Files:** `ToolbarMenuManager.swift`

**Better approach:** Extract event monitoring into a separate handler that notifies the menu manager when the context menu should appear.
