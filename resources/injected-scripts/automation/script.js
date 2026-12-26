// What a program reads and waits for in a page it controls (`AutomationPage`). Runs in an isolated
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

  // The one element matching `selector`, or what to tell the caller instead.
  function single(selector) {
    var found = matches(selector);
    if (found.error) return found;
    return found.list.length === 1 ? { element: found.list[0] } : { count: found.list.length };
  }

  function isVisible(el) {
    return el.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  }

  function squeeze(text) { return (text || "").replace(/\s+/g, " ").trim(); }

  function clip(text, length) { return text.length > length ? text.slice(0, length) + "…" : text; }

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
    // `options`: `format`, `selector`, `limit` (characters), and `start`, the first number free for
    // refs, so that one from an earlier page of this tab can't name an element of this one.
    read: function (options) {
      var root = document.body || document.documentElement;
      if (options.selector) {
        var found = single(options.selector);
        if (!found.element) return found;
        root = found.element;
      }
      var result;
      if (options.format === "outline") {
        result = outline(options.start, options.limit)([root]);
      } else {
        var content = options.format === "html" ? (options.selector ? root : document.documentElement).outerHTML
          : root.innerText || "";
        result = { content: content.slice(0, options.limit), truncated: content.length > options.limit };
      }
      result.nextRef = nextRef;
      return result;
    },

    // Scrolls the element matching `selector` into view, and returns its `rect` in the viewport:
    // left, top, width and height, `cropped` to what fits. No rect for one that isn't visible.
    show: function (options) {
      var found = single(options.selector);
      if (!found.element) return found;
      if (!isVisible(found.element)) return {};
      found.element.scrollIntoView({ block: "nearest", inline: "nearest", behavior: "instant" });
      var box = found.element.getBoundingClientRect();
      var left = Math.max(0, box.left), top = Math.max(0, box.top);
      var width = Math.min(innerWidth, box.right) - left, height = Math.min(innerHeight, box.bottom) - top;
      return { rect: [left, top, width, height], cropped: width < box.width - 1 || height < box.height - 1 };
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
