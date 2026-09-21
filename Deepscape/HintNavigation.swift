//
//  HintNavigation.swift
//  Deepscape
//
//  Keyboard "hint" navigation. On demand, the page overlays a short letter
//  label on every clickable target; typing a label activates that target. The DOM work lives
//  in an injected content script exposing `window.__dsHints` (enter / key / back / exit);
//  native drives it — `LeaderKeyManager+HintNavigation` evaluates those calls and forwards
//  the letters the user types. Injection is gated by the `keyboardHintNavigation` setting
//  (see WebView.addAllScripts), read live so a fresh page reflects it — mirrors LinkHoverBridge.
//
//  The script runs in an ISOLATED content world (`world`), so page CSS/JS can't restyle the
//  overlay, spoof an activation, or read the matching buffer; the overlay itself lives in a
//  Shadow DOM for the same reason. DOM access and synthetic-event dispatch still reach the
//  page — events fire on the shared DOM nodes regardless of world — so the page's own click /
//  mousedown handlers run, which is why a bare `<div>` wired up with addEventListener (no
//  inline onclick, invisible to the DOM) still activates: it's hinted via the cursor:pointer
//  heuristic and driven by a full pointer/mouse event sequence.
//

import WebKit

enum HintNavigation {
    /// The isolated world the content script and every `__dsHints` call share. Both the
    /// injected script and native's `evaluateJavaScript` must target this same world for the
    /// `window.__dsHints` global defined by one to be visible to the other.
    static let world = WKContentWorld.world(name: "DeepscapeHints")

    /// The `keyboard.json` layer name for hint navigation's modal letter layer, entered by the
    /// leader `n` (`hint.enter`) and torn down when the leader session ends.
    static let layerName = "hint"

    /// Injected dormant at document start: it only defines `window.__dsHints`; the overlay is
    /// built lazily when `enter()` is called (by which point the DOM is ready). v1 is main-frame
    /// only — cross-frame hints (each frame computing its own labels, a coordinator merging and
    /// routing keys) are a deliberate follow-up.
    static let userScript = WKUserScript(
        source: jsSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: world
    )

    private static let jsSource = #"""
    (function () {
      if (window.__dsHints) return;

      // Home-row-biased alphabet: the first targets get single-key labels,
      // busy pages spill to two. The label set the generator returns is prefix-free, so a
      // typed prefix never collides with a complete shorter label.
      var ALPHABET = "sadfjklewcmpgh";
      var CLICK_ROLES = { button: 1, link: 1, checkbox: 1, radio: 1, menuitem: 1,
        menuitemcheckbox: 1, menuitemradio: 1, tab: 1, switch: 1, option: 1 };

      var STILL_MS = 200;     // quiet period after the last scroll before hints are recomputed

      var active = false;
      var hints = [];         // { el, label, tag }
      var buffer = "";        // letters typed so far
      var host = null;        // shadow-DOM overlay host
      var root = null;        // its shadow root
      var styleEl = null;     // the shared <style> inside the shadow root
      var settleTimer = null; // pending "scrolling stopped" recompute
      var onMotion = null;    // the scroll/resize listener, while installed
      // Overlay style, supplied by native from the tab's resolved theme: find-match bg/fg, the
      // regular UI font, and a size 0.75× the body size. The fallbacks only apply if `enter` is
      // ever called without them.
      var theme = { bg: "#fde047", fg: "#000000",
                    font: "ui-monospace,SFMono-Regular,Menlo,monospace", fontSize: 11 };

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

      // Every clickable element whose box is on screen and not fully covered by something else.
      // Re-run on `enter` and again each time scrolling stills, so the labels always describe the
      // interactive elements the *current* viewport shows.
      function collect() {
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
          // Skip an element hidden behind an overlay: the topmost element at a point near its
          // corner must be it, its descendant, or its ancestor.
          var x = Math.min(Math.max(r.left + Math.min(r.width / 2, 8), 1), vw - 1);
          var y = Math.min(Math.max(r.top + Math.min(r.height / 2, 8), 1), vh - 1);
          var top = document.elementFromPoint(x, y);
          if (top && !el.contains(top) && !top.contains(el)) continue;
          out.push(el);
        }
        return out;
      }

      // Label generator: breadth-first over the alphabet — each string is a char PREPENDED to a
      // popped shorter one, and every string used as a parent is dropped from the result. Each
      // result is then REVERSED, which is what makes the set prefix-free under left-to-right
      // typing: a multi-char label's shared leading char is one that was consumed as a parent (so
      // its single-char form isn't in the set), so no single-char label is a prefix of a longer
      // one — you get "f" and "sf", never "f" and "fs". Prefix-free is the invariant `key` relies
      // on: pressing a single-char label fires it at once, with no ambiguity against a longer one.
      function hintStrings(count) {
        var out = [""], offset = 0;
        while (out.length - offset < count || out.length === 1) {
          var h = out[offset++];
          for (var i = 0; i < ALPHABET.length; i++) out.push(ALPHABET[i] + h);
        }
        return out.slice(offset, offset + count).map(function (s) {
          return s.split("").reverse().join("");
        }).sort();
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

      // The overlay host and its shadow root persist for the whole hint session; `paint`
      // replaces the badges inside it. Starts transparent — `paint` fades it in.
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

      // (Re)collect the current viewport's targets, label them, and paint their badges — reusing
      // pre-collected `targets` when the caller already has them. Resets the typed buffer, since a
      // fresh collection renumbers the labels. Returns the target count.
      function paint(targets) {
        targets = targets || collect();
        var labels = hintStrings(targets.length);
        hints = targets.map(function (el, i) { return { el: el, label: labels[i], tag: null }; });
        buffer = "";
        // Replace the badges, keeping the shared <style> (the shadow root's first child).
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
        return hints.length;
      }

      // Content is moving (scroll or resize): hide at once — a fixed-position badge would
      // otherwise drift off its target, and a typed letter would match a stale label — then
      // recompute and repaint once things still (the new viewport may show different elements).
      // Capture phase, so scrolling a nested `overflow:auto` container counts, not just the page.
      function handleMotion() {
        if (!active) return;
        buffer = "";
        hints = [];              // stale until repaint — typed letters no-op meanwhile
        host.style.opacity = "0";
        if (settleTimer) clearTimeout(settleTimer);
        settleTimer = setTimeout(function () {
          settleTimer = null;
          if (active) paint();   // fades itself back in
        }, STILL_MS);
      }

      // Show only labels still matching the buffer, advancing their struck-through prefix.
      function refresh() {
        for (var i = 0; i < hints.length; i++) {
          var h = hints[i];
          if (h.label.indexOf(buffer) === 0) {
            h.tag.style.display = "";
            renderLabel(h.tag, h.label, buffer.length);
          } else {
            h.tag.style.display = "none";
          }
        }
      }

      // Fire a full pointer/mouse/click sequence so handlers listening on any of those edges
      // run (menus that open on mousedown, SPA click handlers, plain links alike). Text fields
      // are focused instead, with the caret at the end.
      function activate(el) {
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

      function teardown() {
        if (onMotion) {
          window.removeEventListener("scroll", onMotion, true);
          window.removeEventListener("resize", onMotion, true);
          onMotion = null;
        }
        if (settleTimer) { clearTimeout(settleTimer); settleTimer = null; }
        if (host && host.parentNode) host.parentNode.removeChild(host);
        host = null;
        root = null;
        styleEl = null;
        hints = [];
        buffer = "";
        active = false;
      }

      window.__dsHints = {
        // Paint the overlay and return the number of targets (0 = nothing to hint; native then
        // stays out of capture mode). `opts` carries the badge style: `bg`/`fg` (find-match
        // colors), `font` (regular UI font stack), `fontSize` (px).
        enter: function (opts) {
          try {
            if (opts) {
              if (opts.bg) theme.bg = opts.bg;
              if (opts.fg) theme.fg = opts.fg;
              if (opts.font) theme.font = opts.font;
              if (opts.fontSize) theme.fontSize = opts.fontSize;
            }
            if (active) teardown();
            var targets = collect();
            if (targets.length === 0) return 0;   // nothing to hint; native won't enter the layer
            buildHost();
            paint(targets);
            active = true;
            // Fade out while the page scrolls, recompute once it stills (see handleMotion).
            onMotion = handleMotion;
            window.addEventListener("scroll", onMotion, true);
            window.addEventListener("resize", onMotion, true);
            return hints.length;
          } catch (e) { teardown(); return 0; }
        },
        // Feed one typed letter. Returns "activated" once the prefix is unique (the target is
        // clicked and the overlay removed), else "typing". An invalid key is ignored (buffer
        // unchanged) rather than cancelling.
        key: function (ch) {
          if (!active) return "dismiss";
          var c = (ch || "").toLowerCase();
          if (c.length !== 1) return "typing";
          var next = buffer + c;
          var matches = hints.filter(function (h) { return h.label.indexOf(next) === 0; });
          if (matches.length === 0) return "typing";
          buffer = next;
          if (matches.length === 1) {
            var el = matches[0].el;
            teardown();
            activate(el);
            return "activated";
          }
          refresh();
          return "typing";
        },
        // Delete the last typed letter.
        back: function () {
          if (!active) return "dismiss";
          buffer = buffer.slice(0, -1);
          refresh();
          return "typing";
        },
        exit: function () { teardown(); }
      };
    })();
    """#
}
