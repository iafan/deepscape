//
//  HintNavigation.swift
//  Deepscape
//
//  Keyboard "hint" navigation. On demand, the page overlays a short letter label on every
//  clickable target; typing a label activates that target. The DOM work lives in an injected
//  content script exposing `window.__dsHints`; native (`HintNavigationController`) coordinates
//  it. Injection is gated by the `keyboardHintNavigation` setting (see WebView.addAllScripts),
//  read live so a fresh page reflects it — mirrors LinkHoverBridge.
//
//  The script runs in an ISOLATED content world (`world`), so page CSS/JS can't restyle the
//  overlay, spoof an activation, or read the matching state; the overlay itself lives in a
//  Shadow DOM for the same reason. DOM access and synthetic-event dispatch still reach the
//  page — events fire on the shared DOM nodes regardless of world — so the page's own click /
//  mousedown handlers run, which is why a bare `<div>` wired up with addEventListener (no
//  inline onclick, invisible to the DOM) still activates: it's hinted via the cursor:pointer
//  heuristic and driven by a full pointer/mouse event sequence.
//
//  Cross-frame: the script is injected into EVERY frame (`forMainFrameOnly: false`), each frame
//  autonomous — it collects and hints its own document in its own coordinate space. Native is
//  the coordinator (`HintNavigationController`): each frame registers via the `hintNav` message
//  handler so native learns its `WKFrameInfo`, then native drives every frame directly with
//  `evaluateJavaScript(in: frame, in: world)` — `collect` → assign a globally prefix-free label
//  slice → `paint` → `type` / `activate`. No `window.postMessage` between frames (that lives in
//  the page world); coordination is native-only, so it stays private to the isolated world.
//

import WebKit

enum HintNavigation {
    /// The isolated world the content script and every `__dsHints` call share. Both the
    /// injected script and native's `evaluateJavaScript` must target this same world for the
    /// `window.__dsHints` global defined by one to be visible to the other. The `hintNav`
    /// message handler is registered in this world too, so the page world can't reach it.
    static let world = WKContentWorld.world(name: "DeepscapeHints")

    /// The message-handler name each frame posts to (`register` at load so native learns the
    /// frame's `WKFrameInfo`; `scroll` while hinting). See `HintNavigationController`.
    static let handlerName = "hintNav"

    /// The `keyboard.json` layer name for hint navigation's modal letter layer, entered by the
    /// leader `n` (`hint.enter`) and torn down when the leader session ends.
    static let layerName = "hint"

    /// Debug switch for diagnosing which hint targets a page yields and why. When true, each
    /// frame's `collect` posts an `explain` record per hinted target — the `clickableReason` rule
    /// that matched it, plus the element's tag/id/class, rect, and text — which
    /// `HintNavigationController` dumps to the session log. Use it to see whether a rule
    /// over-hints (too many targets) or misses real ones. Ships off; flip locally, rebuild, then
    /// tail `~/.deepscape/session-debug.log`.
    static let DEBUG_EXPLAIN_HINTS = false

    /// Debug switch for diagnosing why activating a hint does nothing. When true, `fire` posts an
    /// `activate` record — the target's tag/href, whether it was treated as a text input, and
    /// whether any handler called `preventDefault` on the synthetic click — which
    /// `HintNavigationController` dumps to the session log. Use it when a target hints but doesn't
    /// respond (e.g. a link inside an editor whose click is swallowed). Ships off; flip locally,
    /// rebuild, then tail `~/.deepscape/session-debug.log`.
    static let DEBUG_HINT_ACTIVATION = false

    /// Injected dormant at document start into every frame: it defines `window.__dsHints` and
    /// registers the frame with native; the overlay is built lazily when native calls `paint`.
    /// Built once, lazily, on first access — that's `WebView.addAllScripts` reading it — by loading
    /// `resources/injected-scripts/hint-navigation/script.js`, after the rules for what's clickable
    /// that it shares with `AutomationPageScript`, and stripping its `//#if …` debug
    /// regions per the flags below (see `JSPreprocessor`), so a page receives the explain/activate
    /// trace code only when its switch is on rather than an inert copy on every load.
    static let userScript = WKUserScript(
        source: (JSPreprocessor.load("shared/clickable.js") ?? "")
            + JSPreprocessor.loadScript("hint-navigation", defines: [
                "DEBUG_EXPLAIN": DEBUG_EXPLAIN_HINTS,
                "DEBUG_ACTIVATE": DEBUG_HINT_ACTIVATION,
            ]),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: world
    )
}
