// What a program reads, waits for and aims at in a page it controls (`AutomationPage`). Runs in an isolated
// world, so the page can't see or change the element refs. `shared/clickable.js` goes in front of it.
(function () {
  if (globalThis.__dsPage) return;

  // MARK: Refs — short names ("e12") for elements, which last as long as the document. An element
  // keeps its ref from one read to the next.

  var nextRef = 1;
  var refOf = new WeakMap();
  var elementOf = new Map();

  function ref(el) {
    var name = refOf.get(el);
    if (!name) {
      name = "e" + nextRef++;
      refOf.set(el, name);
      elementOf.set(name, new WeakRef(el));
    }
    return name;
  }

  // MARK: Finding

  function matches(selector) {
    try { return { list: Array.from(document.querySelectorAll(selector)) }; }
    catch (e) { return { error: "bad-selector" }; }
  }

  // The one element `options` name by `selector` or `ref`, or what to tell the caller instead.
  function single(options) {
    if (options.ref) {
      var kept = elementOf.get(options.ref);
      var element = kept && kept.deref();
      return element && element.isConnected ? { element: element } : { error: "stale" };
    }
    var found = matches(options.selector);
    if (found.error) return found;
    return found.list.length === 1 ? { element: found.list[0] } : { count: found.list.length };
  }

  function isVisible(el) {
    return el.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  }

  function squeeze(text) { return (text || "").replace(/\s+/g, " ").trim(); }

  function clip(text, length) { return text.length > length ? text.slice(0, length) + "…" : text; }

  // MARK: Acting

  // Fields WebKit gives a native menu, calendar or list of suggestions.
  var PICKERS = { date: "2026-01-31", time: "14:30", "datetime-local": "2026-01-31T14:30", month: "2026-01",
    week: "2026-W05", color: "#ff8800" };

  function fieldKind(el) {
    if (el.tagName === "SELECT") return el.multiple || el.size > 1 ? "" : "select";
    if (el.tagName === "INPUT") {
      if (PICKERS[el.type] || el.list) return "picker";
      return /^(text|search|email|url|tel|password|number)$/.test(el.type) ? "text" : "";
    }
    return el.tagName === "TEXTAREA" || el.isContentEditable ? "text" : "";
  }

  // What's drawn at a point, inside shadow roots too.
  function hit(doc, x, y) {
    var top = doc.elementFromPoint(x, y);
    while (top && top.shadowRoot) {
      var inner = top.shadowRoot.elementFromPoint(x, y);
      if (!inner || inner === top) break;
      top = inner;
    }
    return top;
  }

  function isWithin(node, ancestor) {
    for (; node; node = node.assignedSlot || node.parentNode || node.host) if (node === ancestor) return true;
    return false;
  }

  function brief(el) {
    return "<" + el.tagName.toLowerCase() + (el.id ? " id=" + JSON.stringify(el.id) : "")
      + (el.classList.length ? " class=" + JSON.stringify(clip(el.className.toString(), 60)) : "") + ">";
  }

  // The middle of the part of `el` in view, in its own frame; null when none is.
  function middle(el) {
    var win = el.ownerDocument.defaultView;
    var boxes = Array.from(el.getClientRects());
    for (var i = 0; i < boxes.length; i++) {
      var left = Math.max(0, boxes[i].left), right = Math.min(win.innerWidth, boxes[i].right);
      var top = Math.max(0, boxes[i].top), bottom = Math.min(win.innerHeight, boxes[i].bottom);
      if (right - left >= 1 && bottom - top >= 1) return [(left + right) / 2, (top + bottom) / 2];
    }
    return null;
  }

  // What's in the way of clicking `el` at `point`, or null.
  function cover(el, point) {
    var top = hit(el.ownerDocument, point[0], point[1]);
    if (!top) return "out of view";
    if (isWithin(top, el)) return null;
    var label = top.closest("label");
    return label && label.control === el ? null : "covered by " + brief(top);
  }

  // Where the frame `el` is in starts in the page itself: [0, 0] for the page's own elements.
  function frameOrigin(el) {
    var x = 0, y = 0;
    for (var win = el.ownerDocument.defaultView; win !== window; win = win.parent) {
      var frame = win.frameElement, box = frame.getBoundingClientRect(), style = styleOf(frame);
      x += box.left + frame.clientLeft + parseFloat(style.paddingLeft);
      y += box.top + frame.clientTop + parseFloat(style.paddingTop);
    }
    return [x, y];
  }

  // `point` of a frame's element as one of the page itself, or what covers the frame there.
  function toPage(el, point) {
    for (var win = el.ownerDocument.defaultView; win !== window; win = win.parent) {
      var frame = win.frameElement, inner = frameOrigin(el), outer = frameOrigin(frame);
      point = [point[0] + inner[0] - outer[0], point[1] + inner[1] - outer[1]];
      var top = hit(frame.ownerDocument, point[0], point[1]);
      if (top !== frame) return { obstacle: top ? "covered by " + brief(top) : "out of view" };
      el = frame;
    }
    return { point: point };
  }

  function focusedElement() {
    var el = document.activeElement;
    while (el) {
      var inner = null;
      try {
        inner = el.shadowRoot ? el.shadowRoot.activeElement : el.contentDocument && el.contentDocument.activeElement;
      } catch (e) {}
      if (!inner) break;
      el = inner;
    }
    return el;
  }

  function changed(el) {
    el.dispatchEvent(new Event("input", { bubbles: true, composed: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  }

  var keys = null;

  // MARK: Outline — the page as a person sees it, a line per block of text and per control.

  var SKIPPED = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, HEAD: 1, SVG: 1, OBJECT: 1, EMBED: 1 };
  var BUTTON_INPUTS = { submit: 1, button: 1, reset: 1, image: 1 };
  // Longer than this, a control's text is content to list, not a name.
  var NAME_LENGTH = 200;

  function styleOf(el) { return el.ownerDocument.defaultView.getComputedStyle(el); }

  function nameOf(el) {
    var labelledBy = el.getAttribute("aria-labelledby");
    if (labelledBy) {
      var text = squeeze(labelledBy.split(/\s+/).map(function (id) {
        var label = el.getRootNode().getElementById(id);
        return label ? label.textContent : "";
      }).join(" "));
      if (text) return text;
    }
    var name = squeeze(el.getAttribute("aria-label"));
    if (name) return name;
    if (el.labels && el.labels.length) {
      name = squeeze(Array.from(el.labels).map(function (label) { return label.innerText; }).join(" "));
      if (name) return name;
    }
    if (el.tagName === "INPUT") {
      var type = el.type;
      if (BUTTON_INPUTS[type]) name = squeeze(el.value || el.alt) || (type === "image" ? "" : type);
    } else if (el.tagName !== "SELECT" && el.tagName !== "TEXTAREA" && !el.isContentEditable) {
      name = squeeze(el.innerText);
      if (!name) {
        var image = el.querySelector("img[alt], svg[aria-label], svg title");
        if (image) name = squeeze(image.getAttribute("alt") || image.getAttribute("aria-label") || image.textContent);
      }
    }
    return name || squeeze(el.getAttribute("placeholder") || el.getAttribute("title") || el.getAttribute("name"));
  }

  function kindOf(el) {
    var role = el.getAttribute("role");
    if (role && role !== "presentation" && role !== "none") return role.split(/\s+/)[0];
    switch (el.tagName) {
      case "A": return "link";
      case "BUTTON": case "SUMMARY": return "button";
      case "SELECT": return el.multiple ? "multiple select" : "select";
      case "TEXTAREA": return "textbox";
      case "INPUT":
        if (BUTTON_INPUTS[el.type]) return "button";
        if (el.type === "checkbox" || el.type === "radio") return el.type;
        if (el.type === "file") return "file picker";
        if (el.type === "range") return "slider";
        return el.type === "text" ? "textbox" : "textbox (" + el.type + ")";
    }
    return el.isContentEditable ? "textbox" : "clickable";
  }

  function statesOf(el) {
    var states = [];
    function aria(name) { return el.getAttribute("aria-" + name); }
    if (el.disabled || aria("disabled") === "true") states.push("disabled");
    if (el.checked === true || aria("checked") === "true" || aria("pressed") === "true") states.push("checked");
    if (aria("selected") === "true") states.push("selected");
    var expanded = el.tagName === "SUMMARY" && el.parentElement && el.parentElement.tagName === "DETAILS"
      ? String(el.parentElement.open) : aria("expanded");
    if (expanded === "true") states.push("expanded");
    if (expanded === "false") states.push("collapsed");
    if (el.required || aria("required") === "true") states.push("required");
    if (el.readOnly && el.tagName !== "BUTTON") states.push("read-only");
    if (aria("invalid") === "true") states.push("invalid");
    if (el.getRootNode().activeElement === el) states.push("focused");
    return states.length ? " (" + states.join(", ") + ")" : "";
  }

  function valueOf(el) {
    if (el.tagName === "SELECT") {
      var labels = function (options) { return options.map(function (o) { return JSON.stringify(squeeze(o.label)); }).join(", "); };
      var options = Array.from(el.options);
      return " = " + (labels(options.filter(function (o) { return o.selected; })) || "nothing")
        + "; options: " + labels(options.slice(0, 30)) + (options.length > 30 ? ", … " + options.length + " in all" : "");
    }
    if (el.tagName === "TEXTAREA" || (el.tagName === "INPUT" && !BUTTON_INPUTS[el.type]
        && el.type !== "checkbox" && el.type !== "radio")) {
      if (el.type === "password") return el.value ? " = (hidden)" : "";
      return el.value ? " = " + JSON.stringify(clip(el.value, 500)) : "";
    }
    if (__dsClickable.isEditableHost(el)) {
      var text = squeeze(el.innerText);
      return text ? " = " + JSON.stringify(clip(text, 500)) : "";
    }
    if (el.tagName === "A") return " → " + clip(el.getAttribute("href") || "", 200);
    return "";
  }

  function isField(el) {
    return el.tagName === "INPUT" || el.tagName === "SELECT" || el.tagName === "TEXTAREA"
      || __dsClickable.isEditableHost(el);
  }

  function isControl(el, style) {
    if (el.tagName === "LABEL" || el === document.body || el === document.documentElement) return false;
    if (el.tagName === "INPUT" && el.type === "hidden") return false;
    // The shared rules leave out what's disabled, which a reader still needs to know about.
    if (el.disabled && /^(BUTTON|INPUT|SELECT|TEXTAREA)$/.test(el.tagName)) return true;
    return __dsClickable.reason(el, style) !== "";
  }

  function outline(start, limit) {
    var lines = [], length = 0, truncated = false, text = "", prefix = "", depth = 0;

    function line(content) {
      if (truncated) return;
      content = "  ".repeat(depth) + prefix + content;
      prefix = "";
      length += content.length + 1;
      if (length > limit) truncated = true; else lines.push(content);
    }
    function flush() {
      var content = squeeze(text);
      text = "";
      if (content) line(content);
    }
    function children(el) {
      var nodes = el.tagName === "SLOT" && el.assignedNodes({ flatten: true }).length
        ? el.assignedNodes({ flatten: true }) : (el.shadowRoot || el).childNodes;
      Array.from(nodes).forEach(walk);
    }
    function nested(heading, content) {
      flush();
      line(heading);
      depth++;
      content();
      flush();
      depth--;
    }

    function control(el) {
      flush();
      var name = nameOf(el);
      var head = "[" + ref(el) + "] " + kindOf(el);
      // A card or a row that's clickable as a whole: its contents are listed, not run together.
      var isGroup = !isField(el) && (name.length > NAME_LENGTH || Array.from(el.querySelectorAll("*")).some(function (inner) {
        return /^(A|BUTTON|INPUT|SELECT|TEXTAREA|H[1-6])$/.test(inner.tagName) && isVisible(inner);
      }));
      if (isGroup) {
        nested(head + statesOf(el) + valueOf(el) + ":", function () { children(el); });
      } else {
        line(head + (name ? " " + JSON.stringify(clip(name, NAME_LENGTH)) : "") + statesOf(el) + valueOf(el));
      }
    }

    function frame(el) {
      var name = squeeze(el.title || el.name);
      var head = "frame" + (name ? " " + JSON.stringify(name) : "");
      var inner = null;
      try { inner = el.contentDocument; } catch (e) {}
      if (inner && inner.body) nested(head + ":", function () { walk(inner.body); });
      else { flush(); line(head + " from " + clip(el.src, 200) + " (another site, not listed)"); }
    }

    function walk(node) {
      if (truncated) return;
      if (node.nodeType === Node.TEXT_NODE) {
        var parent = node.parentElement;
        // A label's words are its field's name.
        if (parent && parent.tagName === "LABEL" && parent.control) return;
        if (!parent || styleOf(parent).visibility === "visible") text += node.data;
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE) return;
      var el = node, tag = el.tagName.toUpperCase();
      if (SKIPPED[tag]) return;
      var style = styleOf(el);
      if (style.display === "none" || parseFloat(style.opacity) === 0) return;
      if (tag === "BR") return flush();
      if (tag === "IFRAME") return frame(el);
      if (tag === "IMG") {
        if (squeeze(el.alt) && style.visibility === "visible") text += " [image: " + squeeze(el.alt) + "] ";
        return;
      }
      if (style.visibility === "visible" && isControl(el, style)) return control(el);
      if (tag === "VIDEO" || tag === "AUDIO" || tag === "CANVAS") {
        flush();
        return line(tag.toLowerCase() + (nameOf(el) ? " " + JSON.stringify(nameOf(el)) : ""));
      }

      var isInline = /^(inline|contents)/.test(style.display);
      if (!isInline && tag !== "TD" && tag !== "TH") flush();
      var heading = /^H([1-6])$/.exec(tag);
      var level = heading ? +heading[1] : el.getAttribute("role") === "heading" ? +el.getAttribute("aria-level") || 2 : 0;
      if (level) prefix = "#".repeat(level) + " ";
      else if (tag === "LI") prefix = "- ";
      if (tag === "DETAILS" && !el.open) {
        Array.from(el.children).filter(function (child) { return child.tagName === "SUMMARY"; }).forEach(walk);
      } else {
        children(el);
      }
      if (tag === "TD" || tag === "TH") { if (el.nextElementSibling) text += " | "; }
      else if (!isInline) { flush(); if (level || tag === "LI") prefix = ""; }
    }

    nextRef = Math.max(nextRef, start);
    return function (roots) {
      roots.forEach(walk);
      flush();
      return { content: lines.join("\n"), truncated: truncated };
    };
  }

  globalThis.__dsPage = {
    // `options`: `format`, `limit` (characters), and `start`, the first number free for
    // refs, so that one from an earlier page of this tab can't name an element of this one.
    read: function (options) {
      var root = document.body || document.documentElement;
      if (options.selector || options.ref) {
        var found = single(options);
        if (!found.element) return found;
        root = found.element;
      }
      var result;
      if (options.format === "outline") {
        result = outline(options.start, options.limit)([root]);
      } else {
        var content = options.format === "html" ? (root === document.body ? document.documentElement : root).outerHTML
          : root.innerText || "";
        result = { content: content.slice(0, options.limit), truncated: content.length > options.limit };
      }
      result.nextRef = nextRef;
      return result;
    },

    // Loads the images the page puts off until they're scrolled near. Resolves once they're all
    // there, or after `milliseconds`.
    loadImages: function (options) {
      var waiting = Array.from(document.querySelectorAll("img[loading=lazy i]")).filter(function (image) {
        return !image.complete || !image.naturalWidth;
      });
      waiting.forEach(function (image) { image.loading = "eager"; });
      return new Promise(function (resolve) {
        var limit = setTimeout(done, options.milliseconds);
        function done() {
          clearTimeout(limit);
          waiting.forEach(function (image) { image.loading = "lazy"; });
          resolve({});
        }
        // One that fails to load is as done as it gets.
        Promise.allSettled(waiting.map(function (image) { return image.decode(); })).then(done);
      });
    },

    // The `page` as left, top, width and height, which is also the `area` to take a picture of.
    extent: function () {
      var root = document.documentElement, page = [0, 0, root.scrollWidth, root.scrollHeight];
      return { page: page, area: page };
    },

    // Scrolls an element into view, and returns where it is in the `view` if it fits there, else its
    // `area` of the `page`. Neither for one that isn't visible.
    show: function (options) {
      var found = single(options);
      if (!found.element) return found;
      if (!isVisible(found.element)) return {};
      found.element.scrollIntoView({ block: "nearest", inline: "nearest", behavior: "instant" });
      var box = found.element.getBoundingClientRect(), origin = frameOrigin(found.element);
      var left = box.left + origin[0], top = box.top + origin[1], root = document.documentElement;
      if (left > -1 && top > -1 && left + box.width < innerWidth + 1 && top + box.height < innerHeight + 1) {
        return { view: [left, top, box.width, box.height] };
      }
      return { page: [0, 0, root.scrollWidth, root.scrollHeight],
        area: [left + scrollX, top + scrollY, box.width, box.height] };
    },

    // Where to click an element: a `point` in the viewport and its whole `box`, to tell whether it's
    // moving, or the `obstacle` to clicking it. `kind` says what sort of field it is.
    aim: function (options) {
      var found = single(options), el = found.element;
      if (!el) return found;
      // Transparent is fine: a styled checkbox often has the real one, unseen, on top.
      if (!el.checkVisibility({ visibilityProperty: true })) return { obstacle: "hidden" };
      if (el.matches(":disabled") || el.getAttribute("aria-disabled") === "true") return { obstacle: "disabled" };
      var point = middle(el), obstacle = point ? cover(el, point) : "out of view";
      if (obstacle || toPage(el, point).obstacle) {
        el.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
        point = middle(el);
        if (!point) return { obstacle: el.getClientRects().length ? "out of view" : "hidden" };
        obstacle = cover(el, point);
      }
      var aim = obstacle ? { obstacle: obstacle } : toPage(el, point);
      if (aim.obstacle) return aim;
      var box = el.getBoundingClientRect();
      return { point: aim.point, box: [aim.point[0], aim.point[1], box.width, box.height], kind: fieldKind(el) };
    },

    // Puts the caret at the end of a text field or, with `all`, selects what's in it. Returns the
    // `key` that finishes the job, if one is needed: removing what's selected is typing too.
    placeCaret: function (options) {
      var found = single(options), el = found.element;
      if (!el) return found;
      if (focusedElement() !== el && !isWithin(focusedElement(), el)) el.focus();
      if ("value" in el) {
        if (options.all) {
          el.select();
          return el.value ? { key: "backspace" } : {};
        }
        // Email and number fields don't let a script place the caret.
        try { el.setSelectionRange(el.value.length, el.value.length); } catch (e) { return { key: "cmd+right" }; }
        return {};
      }
      var selection = el.ownerDocument.getSelection();
      selection.selectAllChildren(el);
      if (!options.all) selection.collapseToEnd();
      return options.all && el.textContent ? { key: "backspace" } : {};
    },

    focus: function (options) {
      var found = single(options), el = found.element;
      if (!el) return found;
      el.focus();
      return { focused: el === focusedElement() || isWithin(focusedElement(), el) };
    },

    // Sets a field that has a native picker. One given a value it can't hold comes out empty.
    setValue: function (options) {
      var found = single(options), el = found.element;
      if (!el) return found;
      var old = el.value;
      el.value = options.value;
      if (el.value.toLowerCase() !== options.value.toLowerCase()) {
        el.value = old;
        return { set: false, example: PICKERS[el.type] };
      }
      changed(el);
      return { set: true };
    },

    // Picks the option of a <select> with this `value` or `label`.
    select: function (options) {
      var found = single(options), el = found.element;
      if (!el) return found;
      if (el.tagName !== "SELECT") return { notSelect: true };
      var option = Array.from(el.options).find(function (option) {
        return options.label === undefined ? option.value === options.value : squeeze(option.label) === squeeze(options.label);
      });
      if (!option) return {};
      if (el.matches(":disabled") || option.matches(":disabled")) return { disabled: true };
      el.focus();
      el.value = null;
      option.selected = true;
      changed(el);
      return { selected: { value: option.value, label: squeeze(option.label) } };
    },

    // Counts keys as the page is done with them, in the frame that has focus. Returns the `kind` of
    // field that has it.
    countKeys: function () {
      if (keys) keys.stop();
      var focused = focusedElement();
      var win = focused ? focused.ownerDocument.defaultView : window;
      var counter = { seen: 0, last: performance.now() };
      var listener = function () { counter.seen++; counter.last = performance.now(); };
      counter.stop = function () { win.removeEventListener("keyup", listener, true); };
      win.addEventListener("keyup", listener, true);
      keys = counter;
      return { kind: focused ? fieldKind(focused) : "" };
    },

    // Resolves once `count` keys have come, or none has for a while: a key can move focus to
    // another frame, or the page can keep them to itself.
    keysHandled: function (options) {
      var counter = keys;
      if (!counter) return {};
      counter.last = performance.now();
      return new Promise(function (resolve) {
        var timer = setInterval(function () {
          if (counter.seen < options.count && performance.now() - counter.last < 500) return;
          clearInterval(timer);
          counter.stop();
          resolve({});
        }, 10);
      });
    },

    // Resolves to `{found: true}` once `selector` or `text` is on the page — or, with `gone`, once
    // it isn't — and to `{}` after `milliseconds`, for the caller to go on in whatever page is
    // there by then.
    wait: function (options) {
      var wanted = squeeze(options.text);
      function holds() {
        var isThere;
        if (options.selector) {
          var found = matches(options.selector);
          if (found.error) return found;
          isThere = found.list.some(isVisible);
        } else {
          isThere = !!document.body && squeeze(document.body.innerText).includes(wanted);
        }
        return isThere !== options.gone ? { found: true } : null;
      }
      return new Promise(function (resolve) {
        var now = holds();
        if (now) return resolve(now);
        var last = 0;
        function check() {
          // Reading a page's text is slow, and some pages change without pause.
          if (options.text && performance.now() - last < 50) return;
          last = performance.now();
          var result = holds();
          if (result) end(result);
        }
        var observer = new MutationObserver(check);
        observer.observe(document, { childList: true, subtree: true, attributes: true, characterData: true });
        // For changes that aren't in the document: a style sheet, a transition's end.
        var timer = setInterval(check, 200);
        var limit = setTimeout(function () { end({}); }, options.milliseconds);
        function end(result) {
          observer.disconnect();
          clearInterval(timer);
          clearTimeout(limit);
          resolve(result);
        }
      });
    }
  };
})();
