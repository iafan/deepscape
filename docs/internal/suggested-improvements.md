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

## 3. Event monitoring coupled to menu manager

`ToolbarMenuManager.install()` sets up an `NSEvent.addLocalMonitorForEvents` to detect right-clicks in the title bar area. This window-level event handling is mixed into the menu/state manager.

**Files:** `ToolbarMenuManager.swift`

**Better approach:** Extract event monitoring into a separate handler that notifies the menu manager when the context menu should appear.
