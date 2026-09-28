// Find in page: the search behind Deepscape's find bar. See Deepscape/PageFind.swift for the
// header. Loaded from the bundle via JSPreprocessor (no debug regions).
//
// Matches are found in the page's text nodes and drawn on an overlay of our own, not with the
// CSS Custom Highlight API or WebKit's find highlights: WebKit skips painting a highlight on text
// that can't be selected (user-select: none) or that sits beside a block in an anonymous box, and
// leaves stale strips of its find highlights behind on tall lines. Each match is an opaque box in
// the theme's match color with the matched text redrawn on it, in the page text's own font, as
// the page can't be made to recolor its text.
(function () {
  if (window.__dsFind) return;

  // Past this many matches the search stops and reports a capped count. Every match is a live
  // Range, which the page's own DOM changes must keep updating.
  var MAX_MATCHES = 10000;
  // Text in these elements isn't page text a reader sees.
  var SKIP = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, TEXTAREA: 1, OPTION: 1, TITLE: 1 };

  var ranges = [];
  var index = -1;
  var capped = false;
  // The theme's match colors, `{fg, bg, activeBg}` (`MatchColors` in Swift), passed with every
  // call so a theme change shows on the next step.
  var colors = null;

  var host = null;          // the overlay's host, absolutely positioned at the document origin
  var root = null;          // its shadow root
  var styleEl = null;       // the <style> in the shadow root, rewritten when the colors change
  var layer = null;         // holds the other matches' boxes
  var currentLayer = null;  // holds the current match's boxes, above the rest
  // Box elements, reused across draws. The current match's are a pool of their own, so a redraw
  // while it pops (see `pop`) — the reveal's own scroll triggers one — keeps the animated
  // elements on the current match.
  var boxes = [];
  var currentBoxes = [];
  var frame = 0;            // pending requestAnimationFrame id
  var observers = null;     // mutation/resize observers while matches are shown

  // ── Searching ──────────────────────────────────────────────────────────────

  // A pattern for the query: case-insensitive, and any whitespace in it matches any run of
  // whitespace in the page, which HTML renders collapsed ("a\n   b" reads as "a b").
  function pattern(query) {
    var words = query.trim().split(/\s+/).map(function (w) {
      return w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    });
    var source = words.join("\\s+");
    if (/^\s/.test(query)) source = "\\s+" + source;
    if (/\s$/.test(query) && query.trim()) source += "\\s+";
    return new RegExp(source || "\\s+", "giu");
  }

  // Whether an element's text is rendered and visible; cached per search, as a page's text
  // nodes share few parents.
  function visible(el, cache) {
    var v = cache.get(el);
    if (v === undefined) {
      v = !SKIP[el.nodeName] && (el.checkVisibility
        ? el.checkVisibility({ visibilityProperty: true })
        : el.getClientRects().length > 0);
      cache.set(el, v);
    }
    return v;
  }

  function collect(query) {
    ranges = [];
    index = -1;
    capped = false;
    if (!query) return;
    var re = pattern(query);
    var cache = new Map();
    var walker = document.createTreeWalker(document.body || document.documentElement,
                                           NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      var node = walker.currentNode;
      if (!node.parentElement || !visible(node.parentElement, cache)) continue;
      re.lastIndex = 0;
      var m;
      while ((m = re.exec(node.data))) {
        if (!m[0].length) { re.lastIndex++; continue; }
        if (ranges.length === MAX_MATCHES) { capped = true; return; }
        var range = new Range();
        range.setStart(node, m.index);
        range.setEnd(node, m.index + m[0].length);
        ranges.push(range);
      }
    }
  }

  // The first match at or below the top of the viewport, so a search starts where the reader
  // is rather than jumping to the top of the page.
  function firstInView() {
    for (var i = 0; i < ranges.length; i++) {
      var r = ranges[i].getBoundingClientRect();
      if ((r.width || r.height) && r.bottom >= 0) return i;
    }
    return 0;
  }

  function result() {
    return { total: ranges.length, selected: index < 0 ? 0 : index, capped: capped };
  }

  function activate(i) {
    if (!ranges.length) { index = -1; hide(); return result(); }
    index = ((i % ranges.length) + ranges.length) % ranges.length;
    reveal(ranges[index]);
    show();
    draw();
    pop();
    return result();
  }

  // The current match swells and settles as it becomes current, as Safari's find indicator does,
  // to draw the eye to it — unless the reader has asked for reduced motion.
  function pop() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    for (var i = 0; i < currentBoxes.length; i++) {
      currentBoxes[i].animate(
        [{ transform: "scale(1)" }, { transform: "scale(1.5)", offset: 0.35 },
         { transform: "scale(1)" }],
        { duration: 280, easing: "ease-out" });
    }
  }

  // ── Revealing the current match ───────────────────────────────────────────

  function scrolls(el) {
    var s = getComputedStyle(el);
    return (el.scrollHeight > el.clientHeight && /auto|scroll|hidden|overlay/.test(s.overflowY)) ||
           (el.scrollWidth > el.clientWidth && /auto|scroll|hidden|overlay/.test(s.overflowX));
  }

  // Center `rect` in the box (top, left, height, width) along each axis it doesn't fit inside.
  function offset(rect, top, left, height, width) {
    var outY = rect.top < top || rect.bottom > top + height;
    var outX = rect.left < left || rect.right > left + width;
    return {
      y: outY ? rect.top + rect.height / 2 - (top + height / 2) : 0,
      x: outX ? rect.left + rect.width / 2 - (left + width / 2) : 0,
    };
  }

  // Scroll the match into view through every scroll container it sits in, innermost first, then
  // the window — `scrollIntoView` on its element would center the whole element, which for a
  // long paragraph can leave the match itself off screen.
  function reveal(range) {
    var el = range.startContainer.parentElement;
    for (; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
      if (!scrolls(el)) continue;
      var b = el.getBoundingClientRect();
      var d = offset(range.getBoundingClientRect(), b.top + el.clientTop, b.left + el.clientLeft,
                     el.clientHeight, el.clientWidth);
      if (d.x || d.y) el.scrollBy({ left: d.x, top: d.y, behavior: "instant" });
    }
    var w = offset(range.getBoundingClientRect(), 0, 0, window.innerHeight, window.innerWidth);
    if (w.x || w.y) window.scrollBy({ left: w.x, top: w.y, behavior: "instant" });
  }

  // ── Drawing ───────────────────────────────────────────────────────────────

  // The radius and the current match's shadow match hint navigation's badges.
  function css() {
    return ".m{position:absolute;overflow:hidden;border-radius:3px;background:" + colors.bg +
      ";color:" + colors.fg + ";}" +
      ".m.a{background:" + colors.activeBg + ";box-shadow:0 1px 3px rgba(0,0,0,.4);}" +
      ".m>span{position:absolute;white-space:pre;}";
  }

  function setColors(c) {
    if (colors && c.fg === colors.fg && c.bg === colors.bg && c.activeBg === colors.activeBg) {
      return;
    }
    colors = { fg: c.fg, bg: c.bg, activeBg: c.activeBg };
    if (styleEl) styleEl.textContent = css();
  }

  // The overlay is anchored to the document, not the viewport, so its boxes move with the page
  // as it scrolls, in step with the text under them. Matches in nested scrollers or in fixed and
  // sticky content move independently of it, so every scroll redraws.
  function show() {
    if (!host) {
      host = document.createElement("div");
      host.style.cssText = "position:absolute;top:0;left:0;width:0;height:0;margin:0;padding:0;" +
        "border:0;z-index:2147483647;pointer-events:none;";
      root = host.attachShadow({ mode: "closed" });
      styleEl = document.createElement("style");
      styleEl.textContent = css();
      root.appendChild(styleEl);
      layer = root.appendChild(document.createElement("div"));
      currentLayer = root.appendChild(document.createElement("div"));
    }
    if (!host.isConnected) document.documentElement.appendChild(host);
    if (observers) return;
    window.addEventListener("scroll", schedule, true);  // capture: nested scrollers count too
    window.addEventListener("resize", schedule);
    var mutations = new MutationObserver(schedule);
    mutations.observe(document.documentElement, {
      subtree: true, childList: true, characterData: true, attributes: true,
    });
    var sizes = new ResizeObserver(schedule);
    sizes.observe(document.documentElement);
    if (document.body) sizes.observe(document.body);
    observers = [mutations, sizes];
  }

  function hide() {
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    if (host) host.remove();
    trim(boxes, 0);
    trim(currentBoxes, 0);
    if (!observers) return;
    window.removeEventListener("scroll", schedule, true);
    window.removeEventListener("resize", schedule);
    observers.forEach(function (o) { o.disconnect(); });
    observers = null;
  }

  function schedule() {
    if (!frame) frame = requestAnimationFrame(function () { frame = 0; draw(); });
  }

  // The part of the viewport an element's content shows through: the intersection of its
  // clipping ancestors' padding boxes. Stops at a fixed element, which no ancestor scrolls or
  // clips. Cached per draw, as matches share ancestors.
  function clipOf(el, cache) {
    if (!el || el === document.body || el === document.documentElement) return null;
    if (cache.has(el)) return cache.get(el);
    var s = getComputedStyle(el);
    var clip = s.position === "fixed" ? null : clipOf(el.parentElement, cache);
    if (s.overflowX !== "visible" || s.overflowY !== "visible") {
      var b = el.getBoundingClientRect();
      var own = { left: b.left + el.clientLeft, top: b.top + el.clientTop };
      own.right = own.left + el.clientWidth;
      own.bottom = own.top + el.clientHeight;
      clip = clip ? intersect(clip, own) : own;
    }
    cache.set(el, clip);
    return clip;
  }

  function intersect(a, b) {
    return { left: Math.max(a.left, b.left), top: Math.max(a.top, b.top),
             right: Math.min(a.right, b.right), bottom: Math.min(a.bottom, b.bottom) };
  }

  // Whether something else is painted over a match box — a fixed or sticky header scrolled over
  // it, say. The overlay sits above the whole page, so a box there would show through. Tested at
  // the center of the box's on-screen part; a box wholly off screen can't be hit-tested and is
  // drawn, to be tested once scrolled into view.
  function covered(range, c, vw, vh) {
    var v = intersect(c, { left: 0, top: 0, right: vw, bottom: vh });
    if (v.right <= v.left || v.bottom <= v.top) return false;
    var hit = document.elementFromPoint((v.left + v.right) / 2, (v.top + v.bottom) / 2);
    var el = range.startContainer.parentElement;
    return !!hit && hit !== el && !el.contains(hit) && !hit.contains(el);
  }

  // The properties that shape how text renders, copied onto a match's redrawn text so its glyphs
  // land on the page's own.
  var TEXT_PROPS = ["fontFamily", "fontSize", "fontWeight", "fontStyle", "fontStretch",
                    "fontVariant", "fontFeatureSettings", "fontVariationSettings", "fontKerning",
                    "letterSpacing", "wordSpacing", "textTransform", "textRendering", "direction",
                    "webkitFontSmoothing"];

  function textStyle(el, cache) {
    var t = cache.get(el);
    if (t === undefined) {
      var s = getComputedStyle(el);
      t = { collapses: !/^pre/.test(s.whiteSpace) };
      for (var i = 0; i < TEXT_PROPS.length; i++) t[TEXT_PROPS[i]] = s[TEXT_PROPS[i]];
      cache.set(el, t);
    }
    return t;
  }

  // A match's pieces on screen, one per line it covers: each piece's rect and the part of the
  // match's text shown there. A match on one line is one piece; one that wraps is split where its
  // characters move to the next line.
  function pieces(range) {
    var rects = range.getClientRects();
    if (rects.length === 1) return [{ rect: rects[0], text: range.toString() }];
    var node = range.startContainer, out = [], sub = new Range();
    for (var i = range.startOffset; i < range.endOffset; i++) {
      sub.setStart(node, i);
      sub.setEnd(node, i + 1);
      var r = sub.getBoundingClientRect();
      if (!r.width && !r.height) continue;
      var last = out[out.length - 1];
      if (last && Math.abs(r.top - last.rect.top) < 1) {
        last.text += node.data[i];
        last.rect = { left: Math.min(last.rect.left, r.left), top: last.rect.top,
                      right: Math.max(last.rect.right, r.right), bottom: last.rect.bottom };
      } else {
        out.push({ text: node.data[i],
                   rect: { left: r.left, top: r.top, right: r.right, bottom: r.bottom } });
      }
    }
    return out;
  }

  // Place a box on every match within a screen of the viewport. Boxes further out aren't drawn;
  // scrolling toward them redraws before they come into view.
  function draw() {
    if (!host || !ranges.length) return;
    if (!host.isConnected) document.documentElement.appendChild(host);
    var origin = host.getBoundingClientRect();
    var vw = window.innerWidth, vh = window.innerHeight;
    var band = { left: -vw, top: -vh, right: 2 * vw, bottom: 2 * vh };
    var clips = new Map(), styles = new Map();
    var used = 0, usedCurrent = 0;
    for (var i = 0; i < ranges.length; i++) {
      var range = ranges[i];
      var bounds = range.getBoundingClientRect();
      var empty = !bounds.width && !bounds.height;
      if (empty || bounds.top > band.bottom || bounds.bottom < band.top) continue;
      var el = range.startContainer.parentElement;
      var clip = clipOf(el, clips);
      var parts = pieces(range);
      for (var j = 0; j < parts.length; j++) {
        var r = parts[j].rect;
        if (r.right <= r.left || r.bottom <= r.top) continue;
        var c = intersect(clip ? intersect(r, clip) : r, band);
        if (c.right <= c.left || c.bottom <= c.top || covered(range, c, vw, vh)) continue;
        var box = i === index ? takeBox(currentBoxes, currentLayer, usedCurrent++, "m a")
                              : takeBox(boxes, layer, used++, "m");
        box.style.cssText = "left:" + (c.left - origin.left) + "px;top:" + (c.top - origin.top) +
          "px;width:" + (c.right - c.left) + "px;height:" + (c.bottom - c.top) + "px;";
        paintText(box, parts[j].text, r, c, textStyle(el, styles));
      }
    }
    trim(boxes, used);
    trim(currentBoxes, usedCurrent);
  }

  function takeBox(pool, parent, n, className) {
    var box = pool[n] || (pool[n] = parent.appendChild(document.createElement("div")));
    box.className = className;
    return box;
  }

  function trim(pool, n) {
    while (pool.length > n) pool.pop().remove();
  }

  // Redraw a piece's text on its box, where the page drew it: at the piece's own rect, which a
  // clipped box (`c`) may cut into. A text rect is exactly the font's ascent-to-descent height,
  // so a line-height of that height puts the baseline where the page's is.
  function paintText(box, text, r, c, t) {
    var span = box.firstChild || box.appendChild(document.createElement("span"));
    if (t.collapses) text = text.replace(/\s+/g, " ");
    if (span.textContent !== text) span.textContent = text;
    var st = span.style;
    for (var i = 0; i < TEXT_PROPS.length; i++) st[TEXT_PROPS[i]] = t[TEXT_PROPS[i]];
    st.left = (r.left - c.left) + "px";
    st.top = (r.top - c.top) + "px";
    st.width = (r.right - r.left) + "px";
    st.height = st.lineHeight = (r.bottom - r.top) + "px";
  }

  // ── Provider ──────────────────────────────────────────────────────────────

  window.__dsFind = {
    find: function (query, c) {
      setColors(c);
      collect(query);
      return activate(firstInView());
    },
    findNext: function (c) { setColors(c); return activate(index + 1); },
    findPrev: function (c) { setColors(c); return activate(index - 1); },
    // Leave the current match selected, so the text the reader found is what ⌘C copies.
    clear: function () {
      if (index >= 0 && index < ranges.length) {
        var sel = window.getSelection();
        sel.removeAllRanges();
        sel.addRange(ranges[index].cloneRange());
      }
      ranges = [];
      index = -1;
      capped = false;
      hide();
    },
  };
})();
