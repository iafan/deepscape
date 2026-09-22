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
    /// The `DEBUG_*` flags are compiled into the source as JS literals so the explain and
    /// activation traces are inert (and free) unless their switch is on.
    static let userScript = WKUserScript(
        source: jsSource
            .replacingOccurrences(of: "__DS_DEBUG_EXPLAIN__", with: DEBUG_EXPLAIN_HINTS ? "true" : "false")
            .replacingOccurrences(of: "__DS_DEBUG_ACTIVATE__", with: DEBUG_HINT_ACTIVATION ? "true" : "false"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: world
    )

    private static let jsSource = #"""
    (function () {
      if (window.__dsHints) return;

      var CLICK_ROLES = { button: 1, link: 1, checkbox: 1, radio: 1, menuitem: 1,
        menuitemcheckbox: 1, menuitemradio: 1, tab: 1, switch: 1, option: 1 };

      // Compiled from Swift's HintNavigation.DEBUG_EXPLAIN_HINTS. When true, `collect` posts a
      // per-target record naming the rule that hinted it, for the session-log trace.
      var DEBUG_EXPLAIN = __DS_DEBUG_EXPLAIN__;
      var lastExplain = [];   // explain records for the elements from the last collectTargets()

      // Compiled from Swift's HintNavigation.DEBUG_HINT_ACTIVATION. When true, `fire` posts an
      // `activate` record describing what it dispatched and whether the click was prevented.
      var DEBUG_ACTIVATE = __DS_DEBUG_ACTIVATE__;

      // A stable id for THIS document, returned by `collect` so native can drop duplicate frame
      // handles that resolve to it — a stale about:blank `WKFrameInfo` for an <iframe> whose
      // src/srcdoc later loaded still evaluates in the current document, and two handles hitting
      // it would double-count every target.
      var FRAME_ID = Math.random().toString(36).slice(2) + "-" + Date.now().toString(36);

      // Badge style, supplied by native (via `collect`) from the tab's resolved theme: find-match
      // bg/fg, the regular UI font, and a size 0.75× the body size. Fallbacks only apply if a
      // call ever arrives without them.
      var theme = { bg: "#fde047", fg: "#000000",
                    font: "ui-monospace,SFMono-Regular,Menlo,monospace", fontSize: 11 };

      var targets = [];       // elements from the last collect(), awaiting labels
      var hints = [];         // { el, label, tag }
      var host = null;        // shadow-DOM overlay host
      var root = null;        // its shadow root
      var styleEl = null;     // the shared <style> inside the shadow root
      var active = false;     // has painted hints (owns the scroll listener)
      var scrolled = false;   // posted a scroll to native since the last paint
      var listening = false;  // scroll/resize listeners installed

      function post(msg) {
        try { window.webkit.messageHandlers.hintNav.postMessage(msg); } catch (e) {}
      }

      // The root of an editable region: contentEditable set HERE, not merely inherited from an
      // ancestor. contentEditable is inherited, so every node inside an editor reports editable;
      // the host is the one whose parent isn't. Lets us treat the editor itself as one surface
      // (hint it, focus it) while interactive controls inside it (links, buttons) are handled on
      // their own terms.
      function isEditableHost(el) {
        return el.isContentEditable && (!el.parentElement || !el.parentElement.isContentEditable);
      }

      function isTextInput(el) {
        // Focus-and-place-caret is for the editing surface itself; a control nested in the editor
        // reports editable by inheritance but should be clicked, not focused.
        if (el.isContentEditable) return isEditableHost(el);
        var tag = el.tagName;
        if (tag === "TEXTAREA") return true;
        if (tag === "INPUT") {
          var t = (el.getAttribute("type") || "text").toLowerCase();
          return ["text", "search", "email", "url", "tel", "password", "number",
                  "date", "datetime-local", "month", "week", "time"].indexOf(t) >= 0;
        }
        return false;
      }

      // The rule that makes `el` a hint target, as a short name, or "" if it isn't one. Returning
      // the reason (rather than a bool) lets the DEBUG_EXPLAIN trace attribute each hint to a
      // single rule with no parallel copy of this logic to drift.
      function clickableReason(el, cs) {
        if (el.disabled) return "";
        if (cs.visibility === "hidden" || cs.display === "none" || parseFloat(cs.opacity) === 0) return "";
        var tag = el.tagName;
        if (tag === "A") return el.hasAttribute("href") ? "a[href]" : "";
        if (tag === "BUTTON" || tag === "SELECT" || tag === "TEXTAREA" || tag === "SUMMARY") return tag.toLowerCase();
        if (tag === "INPUT") return (el.getAttribute("type") || "").toLowerCase() !== "hidden" ? "input" : "";
        // contentEditable is inherited, so every element inside an editor (a ProseMirror/TipTap
        // tree of ul/li/p/div wrappers) reports editable and would each be hinted. Credit only the
        // editing host — one hint to focus the editor, not one per node. A non-host editable node
        // is content, so fall through: an interactive control inside the editor (an <a>, a
        // role=button) still matches its own rule below, and a real <input> matched earlier.
        if (isEditableHost(el)) return "contenteditable";
        if (el.hasAttribute("onclick")) return "onclick";
        if (el.hasAttribute("jsaction")) return "jsaction";
        if (el.hasAttribute("tabindex")) return "tabindex";
        var role = el.getAttribute("role");
        if (role && CLICK_ROLES[role]) return "role:" + role;
        // cursor:pointer catches divs wired up via addEventListener (no inline handler to
        // detect). It's inherited, so a pointer <div> reports pointer on every descendant;
        // only credit the element that ORIGINATES it (its parent isn't pointer), so a
        // clickable card isn't hinted once per child.
        if (cs.cursor === "pointer") {
          var p = el.parentElement;
          if (!p || getComputedStyle(p).cursor !== "pointer") return "cursor:pointer";
        }
        return "";
      }

      // Every clickable element whose box is on screen (in THIS frame's viewport) and not fully
      // covered. Re-run on each collect, so the labels describe what the current viewport shows.
      function collectTargets() {
        var out = [];
        lastExplain = [];
        var vw = window.innerWidth, vh = window.innerHeight;
        var els = document.querySelectorAll("*");
        for (var i = 0; i < els.length; i++) {
          var el = els[i];
          var r = el.getBoundingClientRect();
          if (r.width <= 1 || r.height <= 1) continue;
          if (r.bottom <= 0 || r.top >= vh || r.right <= 0 || r.left >= vw) continue;
          var cs = getComputedStyle(el);
          var reason = clickableReason(el, cs);
          if (!reason) continue;
          var x = Math.min(Math.max(r.left + Math.min(r.width / 2, 8), 1), vw - 1);
          var y = Math.min(Math.max(r.top + Math.min(r.height / 2, 8), 1), vh - 1);
          var top = document.elementFromPoint(x, y);
          if (top && !el.contains(top) && !top.contains(el)) continue;
          out.push(el);
          if (DEBUG_EXPLAIN) lastExplain.push(explainRecord(el, r, reason));
        }
        return out;
      }

      // One trace record for a hinted element: the rule that matched, a terse CSS-ish selector,
      // its viewport rect, and a snippet of text. Only built when DEBUG_EXPLAIN is on.
      function explainRecord(el, r, reason) {
        var cls = (typeof el.className === "string" ? el.className : "").trim();
        return {
          reason: reason,
          tag: el.tagName.toLowerCase(),
          id: el.id || "",
          cls: cls.slice(0, 60),
          x: Math.round(r.left), y: Math.round(r.top),
          w: Math.round(r.width), h: Math.round(r.height),
          text: (el.textContent || "").replace(/\s+/g, " ").trim().slice(0, 40)
        };
      }

      // Badge painted in the tab's find-match colors, so a hint reads like a highlighted search
      // match. The typed prefix (`ds-done`) fades; the letters still to type stay full.
      function css() {
        return ".ds-hint{position:fixed;padding:1px 4px;font:bold " + theme.fontSize + "px/1.2 " + theme.font + ";" +
          "color:" + theme.fg + ";background:" + theme.bg + ";border-radius:3px;" +
          "box-shadow:0 1px 3px rgba(0,0,0,.4);white-space:nowrap;transform:translate(-3px,-3px);}" +
          ".ds-done{opacity:.4;}";
      }

      function renderLabel(tag, label, matched) {
        tag.textContent = "";
        for (var i = 0; i < label.length; i++) {
          var s = document.createElement("span");
          s.textContent = label[i].toUpperCase();
          s.className = i < matched ? "ds-done" : "";
          tag.appendChild(s);
        }
      }

      function buildHost() {
        host = document.createElement("div");
        host.style.cssText = "position:fixed;top:0;left:0;width:0;height:0;margin:0;padding:0;" +
          "border:0;z-index:2147483647;pointer-events:none;opacity:0;transition:opacity 110ms ease;";
        root = host.attachShadow({ mode: "open" });
        styleEl = document.createElement("style");
        styleEl.textContent = css();
        root.appendChild(styleEl);
        (document.body || document.documentElement).appendChild(host);
      }

      // Build a badge per hint at its target's current rect, and fade the overlay in.
      function renderTags() {
        styleEl.textContent = css();  // theme may have changed since the host was built
        while (root.lastChild && root.lastChild !== styleEl) root.removeChild(root.lastChild);
        for (var i = 0; i < hints.length; i++) {
          var h = hints[i];
          var r = h.el.getBoundingClientRect();
          var tag = document.createElement("div");
          tag.className = "ds-hint";
          tag.style.left = Math.max(0, r.left) + "px";
          tag.style.top = Math.max(0, r.top) + "px";
          renderLabel(tag, h.label, 0);
          root.appendChild(tag);
          h.tag = tag;
        }
        host.style.opacity = "1";
      }

      // Fire a full pointer/mouse/click sequence so handlers listening on any of those edges run
      // (menus that open on mousedown, SPA click handlers, plain links alike). Text fields are
      // focused instead, with the caret at the end.
      function fire(el) {
        if (isTextInput(el)) {
          try { el.focus(); } catch (e) {}
          try { var v = el.value; if (v != null) el.selectionStart = el.selectionEnd = v.length; } catch (e) {}
          if (DEBUG_ACTIVATE) post({ type: "activate", kind: "textinput", tag: el.tagName.toLowerCase() });
          return;
        }
        var r = el.getBoundingClientRect();
        var cx = r.left + r.width / 2, cy = r.top + r.height / 2;
        var base = { bubbles: true, cancelable: true, composed: true, view: window,
                     clientX: cx, clientY: cy, button: 0 };
        var seq = ["pointerover", "mouseover", "pointerdown", "mousedown", "pointerup", "mouseup", "click"];
        var clickPrevented = false;  // a handler cancelled the synthetic click (dispatchEvent → false)
        try { el.focus && el.focus(); } catch (e) {}
        for (var i = 0; i < seq.length; i++) {
          var type = seq[i];
          try {
            var ev;
            if (type.indexOf("pointer") === 0 && window.PointerEvent) {
              ev = new PointerEvent(type, Object.assign({ pointerId: 1, pointerType: "mouse", isPrimary: true }, base));
            } else {
              ev = new MouseEvent(type, base);
            }
            var accepted = el.dispatchEvent(ev);
            if (type === "click") clickPrevented = !accepted;
          } catch (e) {}
        }
        if (DEBUG_ACTIVATE) {
          post({ type: "activate", kind: "click", tag: el.tagName.toLowerCase(),
                 href: (el.getAttribute && el.getAttribute("href")) || "",
                 target: (el.getAttribute && el.getAttribute("target")) || "",
                 editable: !!el.isContentEditable, clickPrevented: clickPrevented });
        }
      }

      function onScroll() {
        // One notification per scroll burst: native hides all frames and re-collects on stillness.
        if (!active || scrolled) return;
        scrolled = true;
        post({ type: "scroll" });
      }
      function ensureListeners() {
        if (listening) return;
        window.addEventListener("scroll", onScroll, true);  // capture: nested scrollers count too
        window.addEventListener("resize", onScroll, true);
        listening = true;
      }

      function teardown() {
        if (listening) {
          window.removeEventListener("scroll", onScroll, true);
          window.removeEventListener("resize", onScroll, true);
          listening = false;
        }
        if (host && host.parentNode) host.parentNode.removeChild(host);
        host = null; root = null; styleEl = null;
        targets = []; hints = [];
        active = false; scrolled = false;
      }

      window.__dsHints = {
        // Collect this frame's on-screen targets for the current viewport, storing them (and the
        // badge style) for a following `paint`. Returns `{ n, id }`: the count so native can size
        // and slice the global, prefix-free label set across all frames, and this document's id so
        // native can dedup frame handles that resolve to the same document (see FRAME_ID).
        collect: function (opts) {
          try {
            if (opts) {
              if (opts.bg) theme.bg = opts.bg;
              if (opts.fg) theme.fg = opts.fg;
              if (opts.font) theme.font = opts.font;
              if (opts.fontSize) theme.fontSize = opts.fontSize;
            }
            targets = collectTargets();
            if (DEBUG_EXPLAIN) post({ type: "explain", url: location.href, targets: lastExplain });
            return { n: targets.length, id: FRAME_ID };
          } catch (e) { targets = []; return { n: 0, id: FRAME_ID }; }
        },
        // Assign native's label slice to the collected targets (by index) and paint. `labels`
        // length matches the count `collect` returned; an empty slice clears this frame's overlay.
        paint: function (labels) {
          try {
            if (!host) buildHost();
            hints = [];
            for (var i = 0; i < targets.length && i < labels.length; i++) {
              hints.push({ el: targets[i], label: labels[i], tag: null });
            }
            renderTags();
            active = true;
            scrolled = false;
            ensureListeners();
            return true;
          } catch (e) { teardown(); return false; }
        },
        // Filter this frame's hints against the (global) typed buffer, advancing the struck-through
        // prefix on survivors and hiding the rest. Returns how many of this frame's hints survive,
        // which native sums across frames to decide uniqueness.
        type: function (buffer) {
          if (!active) return 0;
          var count = 0;
          for (var i = 0; i < hints.length; i++) {
            var h = hints[i];
            if (h.label.indexOf(buffer) === 0) {
              h.tag.style.display = "";
              renderLabel(h.tag, h.label, buffer.length);
              count++;
            } else {
              h.tag.style.display = "none";
            }
          }
          return count;
        },
        // Activate this frame's single hint matching `buffer` (native calls it on the frame whose
        // `type` returned 1) and tear the overlay down. Returns whether a hint was fired.
        activate: function (buffer) {
          if (!active) return false;
          for (var i = 0; i < hints.length; i++) {
            if (hints[i].label.indexOf(buffer) === 0) {
              var el = hints[i].el;
              teardown();
              fire(el);
              return true;
            }
          }
          return false;
        },
        // Fade the overlay out at once (native calls this on every frame when any frame scrolls),
        // ahead of native re-collecting and repainting once scrolling stills.
        hide: function () {
          if (host) host.style.opacity = "0";
          scrolled = false;  // let a continued scroll re-notify, keeping native's debounce alive
        },
        exit: function () { teardown(); }
      };

      // Announce this frame so native can address it by `WKFrameInfo` for `collect`/`paint`/etc.
      post({ type: "register" });
    })();
    """#
}
