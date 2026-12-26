// Hint-navigation content script. See Deepscape/HintNavigation.swift for the header and the
// native coordinator. Loaded from the bundle and preprocessed by JSPreprocessor: `//#if <NAME>`
// … `//#endif` regions are kept only when the matching Swift flag is on, so debug code is
// injected into a page only when its switch is set. The markers are plain comments, so this file
// is valid, lintable JS on its own. What counts as clickable comes from `shared/clickable.js`, which
// HintNavigation puts in front of it.
(function () {
  if (window.__dsHints) return;

  var isEditableHost = __dsClickable.isEditableHost;
  var clickableReason = __dsClickable.reason;

  //#if DEBUG_EXPLAIN
  // Kept only when HintNavigation.DEBUG_EXPLAIN_HINTS is on: `collect` posts a per-target record
  // naming the rule that hinted it, for the session-log trace.
  var lastExplain = [];   // explain records for the elements from the last collectTargets()
  //#endif

  // A stable id for THIS document, returned by `collect` so native can drop duplicate frame
  // handles that resolve to it — a stale about:blank `WKFrameInfo` for an <iframe> whose
  // src/srcdoc later loaded still evaluates in the current document, and two handles hitting
  // it would double-count every target.
  var FRAME_ID = Math.random().toString(36).slice(2) + "-" + Date.now().toString(36);

  // Badge style, `{bg, fg, font, fontSize}`, supplied by native with every `collect` from the
  // tab's resolved theme (`HintBadgeTheme.json`).
  var theme = null;

  var HINT_NUDGE = 3;     // px a badge is offset up-left of its target's corner
  var HINT_INSET = 1;     // min px between a badge and the viewport's top/left edge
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

  // Every clickable element whose box is on screen (in THIS frame's viewport) and not fully
  // covered. Re-run on each collect, so the labels describe what the current viewport shows.
  function collectTargets() {
    var out = [];
    //#if DEBUG_EXPLAIN
    lastExplain = [];
    //#endif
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
      //#if DEBUG_EXPLAIN
      lastExplain.push(explainRecord(el, r, reason));
      //#endif
    }
    return out;
  }

  //#if DEBUG_EXPLAIN
  // One trace record for a hinted element: the rule that matched, a terse CSS-ish selector,
  // its viewport rect, and a snippet of text.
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
  //#endif

  // Badge painted in the tab's find-match colors, so a hint reads like a highlighted search
  // match. The typed prefix (`ds-done`) fades; the letters still to type stay full.
  function css() {
    return ".ds-hint{position:fixed;padding:1px 4px;font:bold " + theme.fontSize + "px/1.2 " + theme.font + ";" +
      "color:" + theme.fg + ";background:" + theme.bg + ";border-radius:3px;" +
      "box-shadow:0 1px 3px rgba(0,0,0,.4);white-space:nowrap;}" +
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
      // The badge sits a few px up-left of its target so it overlaps the corner; the clamp
      // applies after that nudge, so a target flush with the viewport edge keeps its badge whole
      // and clear of the edge.
      tag.style.left = Math.max(HINT_INSET, r.left - HINT_NUDGE) + "px";
      tag.style.top = Math.max(HINT_INSET, r.top - HINT_NUDGE) + "px";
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
      //#if DEBUG_ACTIVATE
      post({ type: "activate", kind: "textinput", tag: el.tagName.toLowerCase() });
      //#endif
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
    //#if DEBUG_ACTIVATE
    post({ type: "activate", kind: "click", tag: el.tagName.toLowerCase(),
           href: (el.getAttribute && el.getAttribute("href")) || "",
           target: (el.getAttribute && el.getAttribute("target")) || "",
           editable: !!el.isContentEditable, clickPrevented: clickPrevented });
    //#endif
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
        theme = opts;
        targets = collectTargets();
        //#if DEBUG_EXPLAIN
        post({ type: "explain", url: location.href, targets: lastExplain });
        //#endif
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
    // `type` returned 1) and tear the overlay down. With `newTab` set (the new-tab modifier held)
    // and the target a link, return its absolute href so native opens it in a new tab instead of
    // navigating this page; every other target fires a normal same-tab click. Returns the href
    // string in the new-tab-link case, else "".
    activate: function (buffer, newTab) {
      if (!active) return "";
      for (var i = 0; i < hints.length; i++) {
        if (hints[i].label.indexOf(buffer) === 0) {
          var el = hints[i].el;
          teardown();
          if (newTab && el.tagName === "A" && el.hasAttribute("href")) {
            return el.href;  // resolved absolute by the DOM
          }
          fire(el);
          return "";
        }
      }
      return "";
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
