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

    /// Injected dormant at document start into every frame: it defines `window.__dsHints` and
    /// registers the frame with native; the overlay is built lazily when native calls `paint`.
    static let userScript = WKUserScript(
        source: jsSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: world
    )

    private static let jsSource = #"""
    (function () {
      if (window.__dsHints) return;

      var CLICK_ROLES = { button: 1, link: 1, checkbox: 1, radio: 1, menuitem: 1,
        menuitemcheckbox: 1, menuitemradio: 1, tab: 1, switch: 1, option: 1 };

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

      function isTextInput(el) {
        if (el.isContentEditable) return true;
        var tag = el.tagName;
        if (tag === "TEXTAREA") return true;
        if (tag === "INPUT") {
          var t = (el.getAttribute("type") || "text").toLowerCase();
          return ["text", "search", "email", "url", "tel", "password", "number",
                  "date", "datetime-local", "month", "week", "time"].indexOf(t) >= 0;
        }
        return false;
      }

      function isClickable(el, cs) {
        if (el.disabled) return false;
        if (cs.visibility === "hidden" || cs.display === "none" || parseFloat(cs.opacity) === 0) return false;
        var tag = el.tagName;
        if (tag === "A") return el.hasAttribute("href");
        if (tag === "BUTTON" || tag === "SELECT" || tag === "TEXTAREA" || tag === "SUMMARY") return true;
        if (tag === "INPUT") return (el.getAttribute("type") || "").toLowerCase() !== "hidden";
        if (el.isContentEditable) return true;
        if (el.hasAttribute("onclick") || el.hasAttribute("jsaction")) return true;
        if (el.hasAttribute("tabindex")) return true;
        var role = el.getAttribute("role");
        if (role && CLICK_ROLES[role]) return true;
        // cursor:pointer catches divs wired up via addEventListener (no inline handler to
        // detect). It's inherited, so a pointer <div> reports pointer on every descendant;
        // only credit the element that ORIGINATES it (its parent isn't pointer), so a
        // clickable card isn't hinted once per child.
        if (cs.cursor === "pointer") {
          var p = el.parentElement;
          if (!p || getComputedStyle(p).cursor !== "pointer") return true;
        }
        return false;
      }

      // Every clickable element whose box is on screen (in THIS frame's viewport) and not fully
      // covered. Re-run on each collect, so the labels describe what the current viewport shows.
      function collectTargets() {
        var out = [];
        var vw = window.innerWidth, vh = window.innerHeight;
        var els = document.querySelectorAll("*");
        for (var i = 0; i < els.length; i++) {
          var el = els[i];
          var r = el.getBoundingClientRect();
          if (r.width <= 1 || r.height <= 1) continue;
          if (r.bottom <= 0 || r.top >= vh || r.right <= 0 || r.left >= vw) continue;
          var cs = getComputedStyle(el);
          if (!isClickable(el, cs)) continue;
          var x = Math.min(Math.max(r.left + Math.min(r.width / 2, 8), 1), vw - 1);
          var y = Math.min(Math.max(r.top + Math.min(r.height / 2, 8), 1), vh - 1);
          var top = document.elementFromPoint(x, y);
          if (top && !el.contains(top) && !top.contains(el)) continue;
          out.push(el);
        }
        return out;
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
          return;
        }
        var r = el.getBoundingClientRect();
        var cx = r.left + r.width / 2, cy = r.top + r.height / 2;
        var base = { bubbles: true, cancelable: true, composed: true, view: window,
                     clientX: cx, clientY: cy, button: 0 };
        var seq = ["pointerover", "mouseover", "pointerdown", "mousedown", "pointerup", "mouseup", "click"];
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
            el.dispatchEvent(ev);
          } catch (e) {}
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
