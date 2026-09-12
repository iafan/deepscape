# Blocking mouse events over a WKWebView

## The insight

**A sibling `NSView` layered over a `WKWebView` does *not* stop the web content from
receiving mouse events.** WebKit picks up mouse/scroll events through a path that ignores
the overlay's hit testing — so even with an opaque view directly on top (topmost in the
subview order, `hitTest` returning that view), clicks still reach the page and fire its
handlers. This holds for a plain `NSView` and for an `NSHostingView` alike.

What that means in practice: you cannot make a tab-scoped modal (a dialog that covers one
web view but leaves the rest of the window live) by dimming the pane with an in-pane view.

We hit this building the pane-scoped `window.alert / confirm / prompt` dialogs. Symptoms
we saw, and why each ruled out the "just put a view on top" approach:

- **Clicking the "blocked" page still fired its handlers.** Clicking a page button N times
  while the dialog was up queued N alerts, because each native click reached the DOM.
- **A local event monitor could only swallow or pass, never redirect.** Returning `nil`
  from `NSEvent.addLocalMonitorForEvents` drops the event for *everyone* (page protected,
  but the dialog's own buttons die too); returning the event dispatches it — and the web
  view receives it *in addition to* the dialog card. There is no "give it to the card only"
  outcome, because the web view's event path fires whenever `NSApp.sendEvent` dispatches the
  event for that window at all.

Confirmed by instrumentation: with the overlay topmost and `hitTest` returning the hosting
view (and `mouseDown` arriving on it), the WebContent process still queued `alert()` calls
from the same clicks.

## The fix: a child window over the pane

Put the dialog in its own borderless **child window** positioned exactly over the
originating pane. Events over a child window are routed to that window, so the parent
window's web view never receives `sendEvent` for them. The dialog card's buttons work by
normal hit testing *inside* the child window; the page stays visible because the window is
transparent and only a scrim dims it.

```swift
/// A borderless window that can still become key, so a hosted text field accepts typing
/// and Return / Escape shortcuts fire. Never becomes main, so the pane's real window keeps
/// its main-window status behind the modal.
final class PaneModalWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// Presenting (inside the pane's container NSView):
let hosting = NSHostingView(rootView: dialogContent)   // scrim + card
let panel = PaneModalWindow(contentRect: .zero, styleMask: [.borderless],
                            backing: .buffered, defer: false)
panel.contentView = hosting
panel.isOpaque = false          // let the page show through
panel.backgroundColor = .clear  // only the SwiftUI scrim dims
panel.hasShadow = false

// Position over the pane and attach as a child window, ordered above the web view.
let screenRect = parentWindow.convertToScreen(container.convert(container.bounds, to: nil))
panel.setFrame(screenRect, display: true)
parentWindow.addChildWindow(panel, ordered: .above)
panel.makeKeyAndOrderFront(nil)          // Return / Escape / text field
panel.makeFirstResponder(panel.contentView)
```

### Keeping it glued to the pane

A child window follows the parent's *moves* automatically, but you own the rest:

- **Resize / split-drag:** reposition (`setFrame` to the pane's current screen rect) from the
  container's `layout()`.
- **Reparenting:** the tab surface is a shared view that moves between windows/panes; on
  `viewDidMoveToWindow`, re-`addChildWindow` it to the new parent (or `orderOut` + detach
  when the pane leaves the window, i.e. its tab is unselected — which also naturally *defers*
  a background tab's dialog until the tab is shown again).
- **Teardown:** remove the child window in `deinit` so it can't outlive the pane.

## Where this lives

The mechanism is factored into a reusable object rather than baked into the dialog:

- `Deepscape/WebView+EventBlocker.swift` — `PaneEventBlocker` (the reusable
  `present { card }` / `dismiss()` / `sync()` API) and `PaneModalWindow`. It draws the dim scrim
  itself — shaped to per-corner radii the host passes in — and centers the caller's card in a
  window sized to fit it, so the card can overflow a small pane while the scrim stays within it.
- `Deepscape/WebViewContainer.swift` — owns one `eventBlocker`, drives its `sync()` from
  `layout` / `viewDidMoveToWindow`, and exposes `presentJavaScriptDialog` / `dismissJavaScriptDialog`
  (thin wrappers that pass the pane's corner radii and the card).
- `Deepscape/JavaScriptDialogCard.swift` — the SwiftUI card content (the `MessageSheet` on a
  rounded, shadowed panel); the scrim lives in the blocker, not here.
- `Deepscape/WebView+JavaScriptDialogs.swift` — the `WKUIDelegate` methods that build the
  `MessageSheet` and route it through the container.

## Alternatives considered (and why not)

- **In-pane `NSView` overlay + `hitTest`** — the web view still gets the events (the whole
  reason for this note).
- **Local event monitor gating card vs. scrim** — can't redirect; passing a card click also
  leaks it to the page.
- **Hiding the web view** (`isHidden = true`) — stops the events, but the page disappears
  behind the dialog instead of showing through the scrim.
