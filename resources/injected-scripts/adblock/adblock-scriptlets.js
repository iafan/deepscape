// adblock-scriptlets.js — tier-2 scriptlet engine (Phase C).
//
// Runs at documentStart in the PAGE content world (see AdBlockUserScripts): scriptlets exist
// to make the page's own code observe patched globals (a fake ad-config constant, a getter
// that aborts the anti-adblock script, a defused timer), so they must share the page's
// `window`. In an isolated world they would patch a `window` the page never sees.
//
// This is a curated, correct subset of uBlock Origin's scriptlet library — the ones that
// carry the weight against real anti-adblock walls — not full parity (uBO ships 200+).
// Each is implemented to match uBO's documented argument semantics. Unknown scriptlets are
// logged and skipped.
//
// DS_ADBLOCK_RULES / DS_ADBLOCK_HOST and ds* helpers come from the enclosing IIFE.

function dsRandomId() { return Math.random().toString(36).slice(2); }

// Parse a `+js(name, arg1, arg2, …)` body into { name, args }, honoring `\,` escapes.
function dsParseScriptlet(body) {
    if (body.slice(0, 4) !== "+js(") return null;
    var inner = body.slice(4);
    var end = inner.lastIndexOf(")");
    if (end !== -1) inner = inner.slice(0, end);
    var parts = [];
    var cur = "";
    for (var i = 0; i < inner.length; i++) {
        var c = inner[i];
        if (c === "\\" && inner[i + 1] === ",") { cur += ","; i++; continue; }
        if (c === ",") { parts.push(cur); cur = ""; continue; }
        cur += c;
    }
    parts.push(cur);
    var name = (parts.shift() || "").trim();
    for (var j = 0; j < parts.length; j++) parts[j] = parts[j].trim();
    return { name: name, args: parts };
}

// --- shared scriptlet helpers ---

// Map a set-constant value token to its JS value.
function dsConstantValue(raw) {
    switch (raw) {
        case "undefined": return undefined;
        case "false": return false;
        case "true": return true;
        case "null": return null;
        case "noopFunc": return function () {};
        case "trueFunc": return function () { return true; };
        case "falseFunc": return function () { return false; };
        case "noopPromiseResolve": return function () { return Promise.resolve(); };
        case "": case "''": case "emptyStr": return "";
        case "[]": case "emptyArr": return [];
        case "{}": case "emptyObj": return {};
        case "NaN": return NaN;
    }
    var num = Number(raw);
    if (raw !== "" && !isNaN(num) && String(num) === raw) return num;
    return raw;
}

// Walk a dotted `chain` from `root`, calling `defineLeaf(owner, prop)` on the final segment.
// Intermediate segments that don't exist yet get a get/set accessor so the leaf is (re)defined
// once the page creates them — this is what lets set-constant/abort-* work on lazily-built
// objects.
function dsChainDefine(root, chain, defineLeaf) {
    var parts = chain.split(".");
    (function walk(owner, idx) {
        if (!owner) return;
        var prop = parts[idx];
        if (idx === parts.length - 1) { try { defineLeaf(owner, prop); } catch (e) {} return; }
        var v = owner[prop];
        if (v && (typeof v === "object" || typeof v === "function")) { walk(v, idx + 1); return; }
        var desc = Object.getOwnPropertyDescriptor(owner, prop);
        if (desc && !desc.configurable) return;
        var stored = v;
        try {
            Object.defineProperty(owner, prop, {
                configurable: true,
                get: function () { return stored; },
                set: function (nv) {
                    stored = nv;
                    if (nv && (typeof nv === "object" || typeof nv === "function")) walk(nv, idx + 1);
                }
            });
        } catch (e) {}
    })(root, 0);
}

// A request filter for the network scriptlets (prevent-xhr/-fetch, json-prune-*-response),
// built from their space-separated condition argument. A `name:pattern` token tests that
// property of the request; any other token tests the URL — including a full `https://…`
// address, whose colon belongs to the address. Every condition must hold, and a condition on
// a property the request doesn't carry fails. "*" accepts every request, an empty argument none.
function dsRequestFilter(arg) {
    if (arg === "*") return function () { return true; };
    var tests = (arg || "").split(/\s+/).filter(Boolean).map(function (token) {
        var named = /^([A-Za-z]+):(?!\/\/)([\s\S]*)$/.exec(token);
        var prop = named ? named[1] : "url";
        var matches = dsMakeMatcher(named ? named[2] : token);
        return function (request) {
            return request[prop] !== undefined && matches(String(request[prop]));
        };
    });
    if (!tests.length) return function () { return false; };
    return function (request) {
        for (var i = 0; i < tests.length; i++) if (!tests[i](request)) return false;
        return true;
    };
}

// Run `fn` now, at DOMContentLoaded, and on DOM mutations (used by remove-attr/-class).
function dsRunObserving(fn) {
    try { fn(); } catch (e) {}
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", function () { try { fn(); } catch (e) {} });
    try {
        var scheduled = false;
        new MutationObserver(function () {
            if (scheduled) return;
            scheduled = true;
            (typeof requestAnimationFrame === "function" ? requestAnimationFrame : setTimeout)(function () {
                scheduled = false; try { fn(); } catch (e) {}
            });
        }).observe(document.documentElement, { childList: true, subtree: true });
    } catch (e) {}
}

// --- JSON pruning (json-prune, json-prune-xhr-response, json-prune-fetch-response) ---
//
// A rule names JSON paths as dot-separated segments. A segment is a property name or one of:
//   `[]` `{}` `*`  every element of an array / value of an object;
//   `[-]` `{-}`    an element / value removed whole when the rest of the path exists inside
//                  it — `entries.[-].content.itemContent.promotedMetadata` drops promoted
//                  entries rather than just their marker.
// Paths are compiled to step lists once, when the scriptlet is installed.

function dsCompileJsonPath(text) {
    return text.split(".").map(function (segment) {
        if (segment === "[-]" || segment === "{-}") return { drop: true };
        if (segment === "[]" || segment === "{}" || segment === "*") return { each: true };
        return { key: segment };
    });
}

function dsHasOwn(obj, key) { return Object.prototype.hasOwnProperty.call(obj, key); }

// Whether `steps` from index `at` lead to at least one existing property under `node`.
function dsJsonPathFound(node, steps, at) {
    if (node === null || typeof node !== "object") return false;
    var step = steps[at];
    var last = at === steps.length - 1;
    if (step.key !== undefined) {
        if (!dsHasOwn(node, step.key)) return false;
        return last || dsJsonPathFound(node[step.key], steps, at + 1);
    }
    var keys = Object.keys(node);
    if (last) return keys.length > 0;
    for (var i = 0; i < keys.length; i++) if (dsJsonPathFound(node[keys[i]], steps, at + 1)) return true;
    return false;
}

// Delete what `steps` from index `at` name under `node`; returns whether anything was removed.
function dsJsonPathRemove(node, steps, at) {
    if (node === null || typeof node !== "object") return false;
    var step = steps[at];
    var last = at === steps.length - 1;
    var keys, i, removed = false;
    if (step.drop && !last) {
        if (Array.isArray(node)) {
            // Compact in place: the page holds this array, so it must stay the same object.
            var kept = 0;
            for (i = 0; i < node.length; i++) {
                if (dsJsonPathFound(node[i], steps, at + 1)) continue;
                node[kept++] = node[i];
            }
            removed = kept < node.length;
            node.length = kept;
            return removed;
        }
        keys = Object.keys(node);
        for (i = 0; i < keys.length; i++) {
            if (!dsJsonPathFound(node[keys[i]], steps, at + 1)) continue;
            delete node[keys[i]];
            removed = true;
        }
        return removed;
    }
    if (step.key !== undefined) {
        if (!dsHasOwn(node, step.key)) return false;
        if (!last) return dsJsonPathRemove(node[step.key], steps, at + 1);
        delete node[step.key];
        return true;
    }
    if (last) {
        // A trailing wildcard empties the container.
        if (Array.isArray(node)) { removed = node.length > 0; node.length = 0; return removed; }
        keys = Object.keys(node);
        for (i = 0; i < keys.length; i++) delete node[keys[i]];
        return keys.length > 0;
    }
    keys = Object.keys(node);
    for (i = 0; i < keys.length; i++) if (dsJsonPathRemove(node[keys[i]], steps, at + 1)) removed = true;
    return removed;
}

// A json-prune* rule as a function that prunes a parsed payload in place and returns whether it
// changed anything. The `removeArg` paths are deleted only from a payload in which every
// `requireArg` path exists (both are space-separated path lists).
function dsJsonPruner(removeArg, requireArg) {
    function compile(arg) {
        if (arg === "''") return []; // an argument written as explicitly empty
        return (arg || "").split(/\s+/).filter(Boolean).map(dsCompileJsonPath);
    }
    var remove = compile(removeArg);
    var required = compile(requireArg);
    return function (obj) {
        if (!remove.length || obj === null || typeof obj !== "object") return false;
        for (var r = 0; r < required.length; r++) if (!dsJsonPathFound(obj, required[r], 0)) return false;
        var changed = false;
        for (var i = 0; i < remove.length; i++) if (dsJsonPathRemove(obj, remove[i], 0)) changed = true;
        return changed;
    };
}

// The body a pruned response reports: a JSON string is re-serialized only when pruning changed
// it; an already-parsed object (responseType "json") is pruned in place.
function dsPrunedBody(raw, prune) {
    try {
        if (typeof raw === "string") {
            var obj = JSON.parse(raw);
            if (prune(obj)) { dsLog("response pruned"); return JSON.stringify(obj); }
        } else if (prune(raw)) {
            dsLog("response pruned");
        }
    } catch (e) { /* not JSON: leave it as is */ }
    return raw;
}

// A scriptlet's trailing `name, value` argument pairs, from index `start`, as an object.
function dsNamedArgs(args, start) {
    var named = {};
    for (var i = start; i + 1 < args.length; i += 2) named[args[i]] = args[i + 1];
    return named;
}

// The request filter for a json-prune-*-response rule, from its named arguments after the two
// path lists: `propsToMatch` picks the requests, and without it every request is checked.
// Returns null — skip the rule — when it carries any other named condition, since honoring
// only part of it would prune more than the rule asks.
function dsResponseRuleFilter(scriptlet, args) {
    var named = dsNamedArgs(args, 2);
    for (var name in named) {
        if (name !== "propsToMatch") { dsLog(scriptlet + ": unsupported argument", name); return null; }
    }
    return "propsToMatch" in named ? dsRequestFilter(named.propsToMatch) : function () { return true; };
}

// A fetch() call's request, as the properties dsRequestFilter conditions test.
function dsFetchRequest(input, init) {
    var isRequest = typeof Request === "function" && input instanceof Request;
    var body = init && init.body;
    return {
        url: isRequest ? input.url : String(input),
        method: (init && init.method) || (isRequest ? input.method : "GET"),
        mode: (init && init.mode) || (isRequest ? input.mode : "cors"),
        body: typeof body === "string" ? body : undefined
    };
}

// --- the scriptlet library ---

var DS_SCRIPTLETS = {
    "set-constant": function (chain, rawValue) {
        if (!chain) return;
        var value = dsConstantValue(rawValue);
        dsChainDefine(window, chain, function (owner, prop) {
            var desc = Object.getOwnPropertyDescriptor(owner, prop);
            if (desc && !desc.configurable) return;
            Object.defineProperty(owner, prop, {
                configurable: true,
                get: function () { return value; },
                set: function () { /* keep constant */ }
            });
        });
    },

    "abort-on-property-read": function (chain) {
        if (!chain) return;
        dsChainDefine(window, chain, function (owner, prop) {
            var rid = dsRandomId();
            Object.defineProperty(owner, prop, {
                configurable: true,
                get: function () { throw new ReferenceError(rid); },
                set: function () {}
            });
        });
    },

    "abort-on-property-write": function (chain) {
        if (!chain) return;
        dsChainDefine(window, chain, function (owner, prop) {
            var rid = dsRandomId();
            var stored = owner[prop];
            Object.defineProperty(owner, prop, {
                configurable: true,
                get: function () { return stored; },
                set: function () { throw new ReferenceError(rid); }
            });
        });
    },

    // Abort the currently-executing script when it reads `chain`, if its source matches `search`.
    "abort-current-script": function (chain, search) {
        if (!chain) return;
        var matcher = dsMakeMatcher(search || "");
        dsChainDefine(window, chain, function (owner, prop) {
            var desc = Object.getOwnPropertyDescriptor(owner, prop) || {};
            var origGet = desc.get;
            var stored = desc.value;
            Object.defineProperty(owner, prop, {
                configurable: true,
                get: function () {
                    var cs = document.currentScript;
                    if (cs && cs.tagName === "SCRIPT" && matcher(cs.textContent || cs.src || "")) {
                        throw new ReferenceError(dsRandomId());
                    }
                    return origGet ? origGet.call(this) : stored;
                },
                set: function (v) { stored = v; }
            });
        });
    },

    "prevent-setTimeout": function (search, delayArg) { dsWrapTimer("setTimeout", search, delayArg); },
    "prevent-setInterval": function (search, delayArg) { dsWrapTimer("setInterval", search, delayArg); },

    "prevent-addEventListener": function (typeArg, patternArg) {
        var typeMatch = dsMakeMatcher(typeArg || "");
        var patMatch = dsMakeMatcher(patternArg || "");
        var orig = EventTarget.prototype.addEventListener;
        EventTarget.prototype.addEventListener = function (type, listener) {
            try {
                var src = typeof listener === "function" ? listener.toString()
                    : (listener && listener.handleEvent ? listener.handleEvent.toString() : String(listener));
                if (typeMatch(String(type)) && patMatch(src)) { dsLog("addEventListener defused", type); return; }
            } catch (e) {}
            return orig.apply(this, arguments);
        };
        EventTarget.prototype.addEventListener.toString = function () { return orig.toString(); };
    },

    "prevent-fetch": function (propsArg, responseType) {
        if (typeof self.fetch !== "function") return;
        var wanted = dsRequestFilter(propsArg);
        var orig = self.fetch;
        self.fetch = function (input, init) {
            try {
                var request = dsFetchRequest(input, init);
                if (wanted(request)) {
                    dsLog("fetch defused", request.url);
                    var body = responseType === "obj" ? "{}" : "";
                    return Promise.resolve(new Response(body, { status: 200, statusText: "OK" }));
                }
            } catch (e) {}
            return orig.apply(this, arguments);
        };
    },

    "prevent-xhr": function (propsArg) {
        if (typeof XMLHttpRequest !== "function") return;
        var wanted = dsRequestFilter(propsArg);
        var origOpen = XMLHttpRequest.prototype.open;
        var origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function (method, url) {
            this._dsMatch = wanted({ url: String(url), method: String(method) });
            return origOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function () {
            if (!this._dsMatch) return origSend.apply(this, arguments);
            dsLog("xhr defused");
            var xhr = this;
            Object.defineProperty(xhr, "readyState", { configurable: true, get: function () { return 4; } });
            Object.defineProperty(xhr, "status", { configurable: true, get: function () { return 200; } });
            Object.defineProperty(xhr, "responseText", { configurable: true, get: function () { return ""; } });
            Object.defineProperty(xhr, "response", { configurable: true, get: function () { return ""; } });
            setTimeout(function () {
                try {
                    if (typeof xhr.onreadystatechange === "function") xhr.onreadystatechange();
                    xhr.dispatchEvent(new Event("readystatechange"));
                    xhr.dispatchEvent(new Event("load"));
                    xhr.dispatchEvent(new Event("loadend"));
                } catch (e) {}
            }, 1);
        };
    },

    "noeval-if": function (search) {
        var matcher = dsMakeMatcher(search || "");
        var origEval = window.eval;
        try {
            window.eval = function (s) {
                if (matcher(String(s))) { dsLog("eval defused"); return undefined; }
                return origEval(s);
            };
            window.eval.toString = function () { return origEval.toString(); };
        } catch (e) {}
    },

    "nowebrtc": function () {
        var Noop = function () {
            return {
                createDataChannel: function () { return {}; },
                createOffer: function () { return Promise.resolve(); },
                setLocalDescription: function () {}, setRemoteDescription: function () {},
                addEventListener: function () {}, close: function () {}
            };
        };
        ["RTCPeerConnection", "webkitRTCPeerConnection", "mozRTCPeerConnection"].forEach(function (k) {
            if (window[k]) { try { window[k] = Noop; } catch (e) {} }
        });
    },

    "remove-attr": function (attrsArg, selector) {
        var attrs = (attrsArg || "").split("|").map(function (a) { return a.trim(); }).filter(Boolean);
        if (!attrs.length) return;
        var sel = selector && selector.trim() ? selector.trim() : "[" + attrs.join("],[") + "]";
        dsRunObserving(function () {
            var els; try { els = document.querySelectorAll(sel); } catch (e) { return; }
            for (var i = 0; i < els.length; i++) for (var j = 0; j < attrs.length; j++) els[i].removeAttribute(attrs[j]);
        });
    },

    "remove-class": function (classesArg, selector) {
        var classes = (classesArg || "").split("|").map(function (c) { return c.trim(); }).filter(Boolean);
        if (!classes.length) return;
        var sel = selector && selector.trim() ? selector.trim() : "." + classes.join(",.");
        dsRunObserving(function () {
            var els; try { els = document.querySelectorAll(sel); } catch (e) { return; }
            for (var i = 0; i < els.length; i++) for (var j = 0; j < classes.length; j++) els[i].classList.remove(classes[j]);
        });
    },

    "json-prune": function (removeArg, requireArg) {
        if (!removeArg) return;
        var prune = dsJsonPruner(removeArg, requireArg);
        function pruned(obj) { try { prune(obj); } catch (e) {} return obj; }
        var origParse = JSON.parse;
        JSON.parse = function () { return pruned(origParse.apply(this, arguments)); };
        if (window.Response && Response.prototype.json) {
            var origJson = Response.prototype.json;
            Response.prototype.json = function () { return origJson.apply(this, arguments).then(pruned); };
        }
    },

    // Prune the JSON body of matching XHRs before the page reads it — X delivers its promoted
    // posts inside timeline responses. dsResponseRuleFilter picks the requests. The body is
    // pruned once, when the request completes, and `response` / `responseText` report that
    // result from then on.
    "json-prune-xhr-response": function (removeArg, requireArg) {
        if (!removeArg || typeof XMLHttpRequest !== "function") return;
        var wanted = dsResponseRuleFilter("json-prune-xhr-response", arguments);
        if (!wanted) return;
        var prune = dsJsonPruner(removeArg, requireArg);
        var proto = XMLHttpRequest.prototype;
        var innerOpen = proto.open;
        var innerResponse = Object.getOwnPropertyDescriptor(proto, "response");
        var innerText = Object.getOwnPropertyDescriptor(proto, "responseText");
        if (!innerResponse || !innerResponse.get || !innerText || !innerText.get) return;
        var watched = new WeakMap(); // xhr → {} until completed, then { body }
        proto.open = function (method, url) {
            if (wanted({ url: String(url), method: String(method) })) watched.set(this, {});
            else watched.delete(this);
            return innerOpen.apply(this, arguments);
        };
        function body(xhr) {
            var raw = innerResponse.get.call(xhr);
            var entry = watched.get(xhr);
            if (!entry || xhr.readyState !== 4) return raw;
            if (!("body" in entry)) entry.body = dsPrunedBody(raw, prune);
            return entry.body;
        }
        Object.defineProperty(proto, "response", {
            configurable: true, enumerable: innerResponse.enumerable,
            get: function () { return body(this); }
        });
        Object.defineProperty(proto, "responseText", {
            configurable: true, enumerable: innerText.enumerable,
            get: function () {
                var b = watched.has(this) ? body(this) : undefined;
                return typeof b === "string" ? b : innerText.get.call(this);
            }
        });
    },

    // Prune the JSON body of matching fetch() responses — YouTube's player data, for one,
    // carries its ad placements. dsResponseRuleFilter picks the requests. A response that
    // pruning changes reaches the page as a copy carrying the pruned body with the original's
    // status, headers, URL and type; any other response reaches it untouched. A matching
    // response is read in full before the page sees it, so it doesn't stream.
    "json-prune-fetch-response": function (removeArg, requireArg) {
        if (!removeArg || typeof self.fetch !== "function" || typeof Response !== "function") return;
        var wanted = dsResponseRuleFilter("json-prune-fetch-response", arguments);
        if (!wanted) return;
        var prune = dsJsonPruner(removeArg, requireArg);
        var innerFetch = self.fetch;
        self.fetch = function (input, init) {
            var pending = innerFetch.apply(this, arguments);
            var matches = false;
            try { matches = wanted(dsFetchRequest(input, init)); } catch (e) {}
            if (!matches) return pending;
            return pending.then(function (response) {
                return response.clone().text().then(function (text) {
                    var body = dsPrunedBody(text, prune);
                    if (body === text) return response;
                    var copy = new Response(body, {
                        status: response.status, statusText: response.statusText, headers: response.headers
                    });
                    Object.defineProperty(copy, "url", { value: response.url });
                    Object.defineProperty(copy, "redirected", { value: response.redirected });
                    Object.defineProperty(copy, "type", { value: response.type });
                    return copy;
                }).catch(function () { return response; });
            });
        };
    },

    "trusted-click-element": function (selectorsArg, extraMatch, delayArg) {
        if (!selectorsArg) return;
        var selectors = selectorsArg.split(",").map(function (s) { return s.trim(); }).filter(Boolean);
        var delay = delayArg ? parseFloat(delayArg) : 0;
        var clicked = {};
        function tryClick() {
            var done = true;
            for (var i = 0; i < selectors.length; i++) {
                if (clicked[i]) continue;
                var el; try { el = document.querySelector(selectors[i]); } catch (e) { el = null; }
                if (el) { try { el.click(); clicked[i] = true; dsLog("clicked", selectors[i]); } catch (e) {} }
                else done = false;
            }
            return done;
        }
        function start() {
            if (tryClick()) return;
            try {
                var obs = new MutationObserver(function () { if (tryClick()) obs.disconnect(); });
                obs.observe(document.documentElement, { childList: true, subtree: true });
            } catch (e) {}
        }
        if (delay) setTimeout(start, delay);
        else if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
        else start();
    },

    "prevent-window-open": function (arg) {
        var matcher = dsMakeMatcher(arg || "");
        var orig = window.open;
        window.open = function (url) {
            if (matcher(String(url || ""))) { dsLog("window.open defused", url); return null; }
            return orig.apply(this, arguments);
        };
        window.open.toString = function () { return orig.toString(); };
    }
};

// Wrap setTimeout/setInterval to drop a scheduled callback whose source matches `search` and
// whose delay matches `delayArg` (a leading "!" on either negates that condition).
function dsWrapTimer(name, search, delayArg) {
    var orig = window[name];
    if (typeof orig !== "function") return;
    var matcher = dsMakeMatcher(search || "");
    var wantDelay = null, negDelay = false;
    if (delayArg !== undefined && delayArg !== "") {
        var d = delayArg;
        if (d.charAt(0) === "!") { negDelay = true; d = d.slice(1); }
        var parsed = parseInt(d, 10);
        if (!isNaN(parsed)) wantDelay = parsed;
    }
    window[name] = function (fn, delay) {
        try {
            var src = typeof fn === "function" ? fn.toString() : String(fn);
            var delayOk = wantDelay === null ? true : (negDelay ? delay !== wantDelay : delay === wantDelay);
            if (matcher(src) && delayOk) {
                dsLog(name + " defused", src.slice(0, 80));
                return orig.call(window, function () {}, 0); // valid id, but a no-op callback
            }
        } catch (e) {}
        return orig.apply(this, arguments);
    };
    window[name].toString = function () { return orig.toString(); };
}

// Alias → canonical name. Filter lists use both full names and short aliases (and a trailing
// `.js`, which we strip before lookup).
var DS_SCRIPTLET_ALIASES = {
    "set": "set-constant",
    "aopr": "abort-on-property-read",
    "aopw": "abort-on-property-write",
    "acs": "abort-current-script",
    "abort-current-inline-script": "abort-current-script",
    "acis": "abort-current-script",
    "no-setTimeout-if": "prevent-setTimeout",
    "nostif": "prevent-setTimeout",
    "setTimeout-defuser": "prevent-setTimeout",
    "std": "prevent-setTimeout",
    "no-setInterval-if": "prevent-setInterval",
    "nosiif": "prevent-setInterval",
    "setInterval-defuser": "prevent-setInterval",
    "sid": "prevent-setInterval",
    "addEventListener-defuser": "prevent-addEventListener",
    "aeld": "prevent-addEventListener",
    "no-fetch-if": "prevent-fetch",
    "no-xhr-if": "prevent-xhr",
    "noeval": "noeval-if",
    "prevent-eval-if": "noeval-if",
    "ra": "remove-attr",
    "rc": "remove-class",
    "window.open-defuser": "prevent-window-open",
    "no-window-open-if": "prevent-window-open",
    "nowoif": "prevent-window-open"
};

function dsResolveScriptlet(name) {
    var n = name;
    if (n.slice(-3) === ".js") n = n.slice(0, -3);
    return DS_SCRIPTLET_ALIASES[n] || n;
}

// --- run applicable scriptlets ---

var scriptletRules = dsApplicableRules(DS_ADBLOCK_RULES, DS_ADBLOCK_HOST);
for (var i = 0; i < scriptletRules.length; i++) {
    var parsed = dsParseScriptlet(scriptletRules[i].body);
    if (!parsed || !parsed.name) continue;
    var fn = DS_SCRIPTLETS[dsResolveScriptlet(parsed.name)];
    if (!fn) { dsLog("unknown scriptlet", parsed.name); continue; }
    try { fn.apply(null, parsed.args); }
    catch (e) { dsLog("scriptlet failed", parsed.name, e); }
}
