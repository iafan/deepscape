// adblock-cosmetic.js — tier-2 cosmetic engine (Phase B).
//
// Runs at documentStart in an ISOLATED content world (see AdBlockUserScripts): it only
// touches the shared DOM, never page globals, so pages can't see or fingerprint it. Handles
// the element-hiding a WebKit content-blocker can't: dual-scoped `##` hides, `#$#` style
// injection, procedural cosmetics (`:has-text`, `:upward`, `:remove`, …), and `#@#` un-hides.
//
// DS_ADBLOCK_RULES / DS_ADBLOCK_HOST and the ds* helpers are provided by the enclosing IIFE.

var rules = dsApplicableRules(DS_ADBLOCK_RULES, DS_ADBLOCK_HOST);

var hideSelectors = [];   // kind 'hide'  — plain CSS selectors to display:none
var styleBodies = [];     // kind 'style' — full "selector { css }" blocks (#$#)
var proceduralBodies = []; // kind 'procedural'
var unhide = Object.create(null); // kind 'exception' — selector bodies to NOT hide

for (var i = 0; i < rules.length; i++) {
    var r = rules[i];
    if (r.kind === "hide") hideSelectors.push(r.body);
    else if (r.kind === "style") styleBodies.push(r.body);
    else if (r.kind === "procedural") proceduralBodies.push(r.body);
    else if (r.kind === "exception") unhide[r.body] = true;
}

// A `#@#selector` un-hides that exact selector on this host.
hideSelectors = hideSelectors.filter(function (s) { return !unhide[s]; });

// --- 1. Static hiding + style injection via a single <style> element ---

function dsInjectStyle(css) {
    try {
        var style = document.createElement("style");
        style.textContent = css;
        (document.head || document.documentElement).appendChild(style);
    } catch (e) { dsLog("style inject failed", e); }
}

var css = "";
if (hideSelectors.length) {
    css += hideSelectors.join(",\n") + "{display:none!important;}\n";
}
for (var s = 0; s < styleBodies.length; s++) css += styleBodies[s] + "\n";
if (css) dsInjectStyle(css);

// --- 2. Procedural engine ---
//
// A procedural selector is a plain-CSS prefix followed by procedural operators, e.g.
// `.ad:has-text(sponsored):upward(2)`. We parse it into { prefix, ops[], action }, evaluate
// it against the DOM, and hide/remove/style the resulting elements — re-running under a
// MutationObserver so it catches nodes added after load.

// `:not()` is deliberately NOT here: it is standard CSS (`:not(.foo)`), so it must stay in
// the selector and be evaluated by querySelectorAll. Treating it as a procedural op truncated
// selectors and mis-applied `:style()` to the wrong (and far too many) elements. The rare
// `:not(:has-text(…))` form degrades to a skipped rule rather than a mangled one.
var PROC_OPS = {
    "has-text": 1, "contains": 1, "has": 1, "matches-css": 1,
    "matches-css-before": 1, "matches-css-after": 1, "matches-attr": 1, "matches-path": 1,
    "min-text-length": 1, "upward": 1, "nth-ancestor": 1, "xpath": 1, "watch-attr": 1,
    "remove": 1, "style": 1, "matches-property": 1
};

// Split "sel:op(arg):op2(arg2)" at top-level (paren-depth 0) procedural-op boundaries.
// A `:` that isn't a known procedural op (`:hover`, `:nth-child(2)`, …) stays in the CSS.
function dsParseProcedural(body) {
    var prefix = "";
    var ops = [];
    var i = 0, depth = 0, n = body.length;
    var buf = "";
    while (i < n) {
        var c = body[i];
        if (c === "\\") { buf += c + (body[i + 1] || ""); i += 2; continue; }
        if (depth === 0 && c === ":") {
            var rest = body.slice(i + 1);
            var m = /^([a-z-]+)\(/.exec(rest);
            if (m && PROC_OPS[m[1]]) {
                if (ops.length === 0) prefix = buf; // text before the first op is the CSS prefix
                buf = "";
                var opName = m[1];
                var start = i + 1 + m[0].length; // just past "name("
                var d = 1, j = start, arg = "";
                while (j < n && d > 0) {
                    var cc = body[j];
                    if (cc === "\\") { arg += cc + (body[j + 1] || ""); j += 2; continue; }
                    if (cc === "(") d++;
                    else if (cc === ")") { d--; if (d === 0) break; }
                    arg += cc;
                    j++;
                }
                ops.push({ name: opName, arg: arg });
                i = j + 1;
                continue;
            }
        }
        buf += c;
        i++;
    }
    if (ops.length === 0) prefix = buf;
    if (!prefix) prefix = "*";

    var action = { type: "hide" };
    if (ops.length) {
        var last = ops[ops.length - 1];
        if (last.name === "remove") { ops.pop(); action = { type: "remove" }; }
        else if (last.name === "style") { ops.pop(); action = { type: "style", css: last.arg }; }
    }
    return { prefix: prefix, ops: ops, action: action };
}

function dsTextArg(arg) {
    // has-text/contains accept a bare string or /regex/.
    if (arg.length > 1 && arg.charAt(0) === "/") {
        var end = arg.lastIndexOf("/");
        if (end > 0) {
            try { return new RegExp(arg.slice(1, end), arg.slice(end + 1)); } catch (e) { /* string */ }
        }
    }
    return arg;
}

function dsApplyOp(els, op) {
    var out = [];
    var k;
    switch (op.name) {
        case "has-text":
        case "contains": {
            var t = dsTextArg(op.arg);
            for (k = 0; k < els.length; k++) {
                var txt = els[k].textContent || "";
                if (t instanceof RegExp ? t.test(txt) : txt.indexOf(t) !== -1) out.push(els[k]);
            }
            return out;
        }
        case "min-text-length": {
            var min = parseInt(op.arg, 10) || 0;
            for (k = 0; k < els.length; k++) if ((els[k].textContent || "").length >= min) out.push(els[k]);
            return out;
        }
        case "has": {
            for (k = 0; k < els.length; k++) {
                try { if (els[k].querySelector(op.arg)) out.push(els[k]); } catch (e) {}
            }
            return out;
        }
        case "not": {
            for (k = 0; k < els.length; k++) {
                try { if (!els[k].matches(op.arg)) out.push(els[k]); } catch (e) { out.push(els[k]); }
            }
            return out;
        }
        case "matches-css":
        case "matches-css-before":
        case "matches-css-after": {
            var pseudo = op.name === "matches-css-before" ? "::before"
                : op.name === "matches-css-after" ? "::after" : null;
            var idx = op.arg.indexOf(":");
            if (idx === -1) return els;
            var prop = op.arg.slice(0, idx).trim();
            var valMatch = dsMakeMatcher(op.arg.slice(idx + 1).trim());
            for (k = 0; k < els.length; k++) {
                try {
                    var cs = getComputedStyle(els[k], pseudo);
                    if (valMatch(cs.getPropertyValue(prop))) out.push(els[k]);
                } catch (e) {}
            }
            return out;
        }
        case "matches-attr": {
            var eq = op.arg.indexOf("=");
            var name = eq === -1 ? op.arg.trim() : op.arg.slice(0, eq).trim();
            var attrMatch = eq === -1 ? null : dsMakeMatcher(op.arg.slice(eq + 1).trim());
            for (k = 0; k < els.length; k++) {
                if (!els[k].hasAttribute(name)) continue;
                if (!attrMatch || attrMatch(els[k].getAttribute(name))) out.push(els[k]);
            }
            return out;
        }
        case "matches-path": {
            var pathMatch = dsMakeMatcher(op.arg.trim());
            return pathMatch(location.pathname + location.search) ? els : [];
        }
        case "upward":
        case "nth-ancestor": {
            var num = parseInt(op.arg, 10);
            for (k = 0; k < els.length; k++) {
                var el = els[k];
                if (op.name === "upward" && isNaN(num)) {
                    // upward(selector): nearest ancestor (excluding self) matching the selector.
                    var anc = el.parentElement ? el.parentElement.closest(op.arg) : null;
                    if (anc && out.indexOf(anc) === -1) out.push(anc);
                } else {
                    for (var up = 0; up < num && el; up++) el = el.parentElement;
                    if (el && out.indexOf(el) === -1) out.push(el);
                }
            }
            return out;
        }
        case "xpath": {
            for (k = 0; k < els.length; k++) {
                try {
                    var res = document.evaluate(op.arg, els[k], null,
                        XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null);
                    for (var x = 0; x < res.snapshotLength; x++) {
                        var node = res.snapshotItem(x);
                        if (node && node.nodeType === 1 && out.indexOf(node) === -1) out.push(node);
                    }
                } catch (e) {}
            }
            return out;
        }
        case "watch-attr":
        case "matches-property":
            return els; // no-op filters; the observer already re-runs on change
        default:
            return els;
    }
}

function dsEvalProcedural(rule) {
    var els;
    try {
        els = rule.prefix === "*"
            ? Array.prototype.slice.call(document.querySelectorAll("*"))
            : Array.prototype.slice.call(document.querySelectorAll(rule.prefix));
    } catch (e) { return []; }
    for (var o = 0; o < rule.ops.length && els.length; o++) {
        els = dsApplyOp(els, rule.ops[o]);
    }
    return els;
}

// Pull any `:matches-media((query))` out of a selector: those are viewport conditions, not
// element matches, so a static rule wraps them in `@media` (which re-evaluates on resize) and
// leaves a clean CSS selector behind. Returns { selector, media: [query, …] }.
function dsExtractMediaQueries(selector) {
    var queries = [];
    var marker = ":matches-media(";
    var idx;
    while ((idx = selector.indexOf(marker)) !== -1) {
        var start = idx + marker.length, depth = 1, j = start;
        while (j < selector.length && depth > 0) {
            var c = selector[j];
            if (c === "(") depth++;
            else if (c === ")") { depth--; if (depth === 0) break; }
            j++;
        }
        queries.push(selector.slice(start, j).trim());
        selector = selector.slice(0, idx) + selector.slice(j + 1);
    }
    return { selector: selector.trim(), media: queries };
}

var procedural = [];
var staticStyleRules = []; // plain-selector :style() rules, injected as a stylesheet (below)
for (var p = 0; p < proceduralBodies.length; p++) {
    if (unhide[proceduralBodies[p]]) continue;
    try {
        var parsedProc = dsParseProcedural(proceduralBodies[p]);
        // A `:style()` whose prefix is pure CSS (no procedural operators left) becomes a
        // persistent stylesheet rule instead of a one-time inline-style mutation — the way uBO
        // handles it. An `!important` author rule beats the page's non-important inline style
        // and, crucially, survives the page re-writing that inline style on re-render (our
        // MutationObserver watches childList only, so inline-style overrides would otherwise be
        // silently clobbered — e.g. mail.ru's grid-template-columns reflow).
        if (parsedProc.ops.length === 0 && parsedProc.action.type === "style") {
            var ex = dsExtractMediaQueries(parsedProc.prefix);
            staticStyleRules.push({ selector: ex.selector, css: parsedProc.action.css, media: ex.media });
        } else {
            procedural.push(parsedProc);
        }
    } catch (e) { dsLog("bad procedural selector", proceduralBodies[p], e); }
}
if (staticStyleRules.length) {
    dsInjectStyle(staticStyleRules.map(function (r) {
        var rule = r.selector + "{" + r.css + "}";
        for (var q = r.media.length - 1; q >= 0; q--) rule = "@media " + r.media[q] + "{" + rule + "}";
        return rule;
    }).join("\n") + "\n");
}

if (procedural.length) {
    var HIDDEN = "data-ds-adblock-hidden";

    function dsApplyProcedural() {
        for (var q = 0; q < procedural.length; q++) {
            var rule = procedural[q];
            var els = dsEvalProcedural(rule);
            for (var e = 0; e < els.length; e++) {
                var el = els[e];
                if (rule.action.type === "remove") {
                    if (el.parentNode) el.parentNode.removeChild(el);
                } else if (rule.action.type === "style") {
                    el.style.cssText += ";" + rule.action.css;
                } else if (!el.hasAttribute(HIDDEN)) {
                    el.setAttribute(HIDDEN, "");
                    el.style.setProperty("display", "none", "important");
                }
            }
        }
    }

    var scheduled = false;
    function dsScheduleProcedural() {
        if (scheduled) return;
        scheduled = true;
        var run = function () { scheduled = false; dsApplyProcedural(); };
        if (typeof requestAnimationFrame === "function") requestAnimationFrame(run);
        else setTimeout(run, 16);
    }

    dsApplyProcedural();
    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", dsApplyProcedural);
    }
    try {
        // childList/subtree only — observing attributes would re-fire on our own inline-style
        // and marker writes, looping forever.
        new MutationObserver(dsScheduleProcedural).observe(
            document.documentElement, { childList: true, subtree: true }
        );
    } catch (e) { dsLog("observer failed", e); }
}
