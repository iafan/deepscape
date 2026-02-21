# Suggested Improvements

Separation of concerns issues identified in the codebase.

## 1. WindowController mixes state management with NSWindow manipulation

`WindowController` holds UI state (`alwaysOnTop`, `compactToolbar`, etc.) but also directly manipulates `NSWindow` properties like `window.level`, `window.toolbarStyle`, `window.styleMask` in toggle methods and `apply()`.

**Files:** `WindowController.swift`

**Better approach:** Extract window manipulation into a `WindowStateApplier` that takes desired state and applies it to an NSWindow. Keep `WindowController` focused on state and menu interactions.

## 2. ConfigSyncManager reaches into WindowController's static registry

`ConfigSyncManager` directly accesses `WindowController.allControllers` in multiple places to find windows by config path, find blank windows, and close windows. This couples config syncing to an internal implementation detail.

**Files:** `ConfigSyncManager.swift`, `WindowController.swift`

**Better approach:** Create a `WindowRegistry` service with methods like `findByConfigPath()`, `findBlank()`, etc. Both managers interact through this registry rather than one reaching into the other's internals.

## 3. Event monitoring coupled to window controller

`WindowController.install()` sets up an `NSEvent.addLocalMonitorForEvents` to detect right-clicks in the title bar area. This window-level event handling is mixed into the window controller.

**Files:** `WindowController.swift`

**Better approach:** Extract event monitoring into a separate handler that notifies the window controller when the context menu should appear.
