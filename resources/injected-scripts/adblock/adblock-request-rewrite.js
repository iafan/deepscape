// adblock-request-rewrite.js — tier-2 engine for `$removeparam` / `$uritransform` network rules.
//
// WebKit's content blocker can only block or allow a request, so these rules rewrite URLs here
// instead, in the PAGE content world, by wrapping XMLHttpRequest.open and fetch(). That reaches
// only requests the page makes from script, which is why FilterRuleParser accepts a rewrite
// rule only when it applies to `xhr`. Concatenated ahead of adblock-scriptlets.js (see
// AdBlockUserScripts), so these wrappers sit innermost.
//
// Semantics follow uBlock Origin: every rule is matched against the URL the page asked for; a
// matching `@@` exception cancels the non-important rules of its operation with the same value
// (any value, when the exception's own is empty); uritransform applies once (the first rule that
// changes the URL), then every matching removeparam applies to the result.
//
// DS_ADBLOCK_RULES / DS_ADBLOCK_HOST and ds* helpers come from the enclosing IIFE.

(function () {
    var rules = [];
    var all = dsApplicableRules(DS_ADBLOCK_RULES, DS_ADBLOCK_HOST);
    for (var i = 0; i < all.length; i++) {
        if (all[i].kind !== "request-rewrite" || !all[i].rewrite) continue;
        var compiled = dsCompileRewrite(all[i]);
        if (compiled) rules.push(compiled);
    }
    if (!rules.some(function (r) { return !r.exception; })) return;

    if (typeof XMLHttpRequest === "function") {
        var innerOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (method, url) {
            var next = dsRewriteRequestUrl(rules, url);
            if (next === null) return innerOpen.apply(this, arguments);
            var args = Array.prototype.slice.call(arguments);
            args[1] = next;
            return innerOpen.apply(this, args);
        };
    }

    if (typeof self.fetch === "function") {
        var innerFetch = self.fetch;
        self.fetch = function (input, init) {
            var isRequest = typeof Request === "function" && input instanceof Request;
            var next = dsRewriteRequestUrl(rules, isRequest ? input.url : input);
            if (next === null) return innerFetch.apply(this, arguments);
            var rewritten;
            // A Request is rebuilt around the new URL, keeping its method, headers and body.
            try { rewritten = isRequest ? new Request(next, input) : next; }
            catch (e) { dsLog("rewrite: could not rebuild request", e); return innerFetch.apply(this, arguments); }
            return arguments.length > 1 ? innerFetch.call(this, rewritten, init) : innerFetch.call(this, rewritten);
        };
    }
})();

// A rule's rewrite, compiled once: its URL test and the function that rewrites a URL object in
// place (returning whether it changed anything). Null, with a log line, when a value is invalid.
function dsCompileRewrite(rule) {
    var spec = rule.rewrite;
    var urlTest;
    try { urlTest = new RegExp(spec.urlRegex, spec.matchCase ? "" : "i"); }
    catch (e) { dsLog("rewrite: bad pattern", rule.body); return null; }
    var apply = null;
    if (!spec.isException) {
        apply = spec.operation === "removeparam" ? dsParamRemover(spec.value)
            : spec.operation === "uritransform" ? dsUriTransformer(spec.value, spec.urlRegex)
            : null;
        if (!apply) { dsLog("rewrite: unsupported value", rule.body); return null; }
    }
    return {
        body: rule.body,
        operation: spec.operation,
        value: spec.value,
        exception: !!spec.isException,
        important: !!spec.isImportant,
        loadType: spec.loadType || null,
        urlTest: urlTest,
        apply: apply
    };
}

// The rewritten absolute URL for a request to `rawUrl`, or null when no rule changes it.
function dsRewriteRequestUrl(rules, rawUrl) {
    var url;
    try { url = new URL(String(rawUrl), document.baseURI); } catch (e) { return null; }
    if (url.protocol !== "http:" && url.protocol !== "https:") return null;
    var original = url.href;
    var thirdParty = dsIsThirdParty(url.hostname, DS_ADBLOCK_HOST);
    var matching = rules.filter(function (r) {
        if (r.loadType === "third-party" && !thirdParty) return false;
        if (r.loadType === "first-party" && thirdParty) return false;
        return r.urlTest.test(original);
    });
    if (!matching.length) return null;

    var exceptions = matching.filter(function (r) { return r.exception; });
    function cancelled(rule) {
        if (rule.important) return false;
        for (var i = 0; i < exceptions.length; i++) {
            var x = exceptions[i];
            if (x.operation === rule.operation && (x.value === "" || x.value === rule.value)) {
                dsLog("rewrite: excepted", rule.body, "by", x.body, "for", original);
                return true;
            }
        }
        return false;
    }
    var applied = [];
    function run(operation, once) {
        for (var i = 0; i < matching.length; i++) {
            var r = matching[i];
            if (r.exception || r.operation !== operation || cancelled(r)) continue;
            var changed = false;
            try { changed = r.apply(url); } catch (e) { dsLog("rewrite: failed", r.body, e); }
            if (!changed) continue;
            applied.push(r.body);
            if (once) return;
        }
    }
    run("uritransform", true);
    run("removeparam", false);
    if (url.href === original) return null;
    dsLog("rewrite:", original, "→", url.href, "by", applied.join(" ; "));
    return url.href;
}

// Whether a request to `requestHost` is third-party to a page on `pageHost`: their registrable
// domains differ. Without the Public Suffix List the registrable domain is approximated as the
// last two labels, or three under a two-letter country code with a generic second level
// (`example.co.uk`, `example.com.au`).
function dsIsThirdParty(requestHost, pageHost) {
    return dsSiteOf(requestHost) !== dsSiteOf(pageHost);
}

function dsSiteOf(host) {
    host = String(host || "").toLowerCase().replace(/\.$/, "");
    if (/^[\d.]+$/.test(host) || host.indexOf(":") !== -1) return host; // IP address
    var labels = host.split(".");
    var n = labels.length;
    if (n <= 2) return host;
    var keep = labels[n - 1].length === 2 && /^(co|com|net|org|gov|edu|ac|or|ne|go|gob|nic|mil)$/.test(labels[n - 2]) ? 3 : 2;
    return labels.slice(n - keep).join(".");
}

// A removeparam value as a function that drops the matching query parameters from a URL object.
// A name matches exactly; a `/regex/flags` is tested against `name=value`; a leading `~` keeps
// only the matches instead; an empty value drops the whole query.
function dsParamRemover(value) {
    if (value === "") {
        return function (url) {
            if (!url.search) return false;
            url.search = "";
            return true;
        };
    }
    var keepMatches = false;
    if (value.charAt(0) === "~") { keepMatches = true; value = value.slice(1); }
    var matches;
    var regex = /^\/(.+)\/([a-z]*)$/.exec(value);
    if (regex) {
        var re;
        try { re = new RegExp(regex[1], regex[2]); } catch (e) { return null; }
        matches = function (name, val) { return re.test(name + "=" + val); };
    } else {
        matches = function (name) { return name === value; };
    }
    return function (url) {
        if (url.search.length < 2) return false;
        // Split the raw query so the parameters kept stay encoded exactly as the page wrote them.
        var parts = url.search.slice(1).split("&");
        var kept = parts.filter(function (part) {
            var eq = part.indexOf("=");
            var name = dsDecodeQueryPart(eq === -1 ? part : part.slice(0, eq));
            var val = eq === -1 ? "" : dsDecodeQueryPart(part.slice(eq + 1));
            return matches(name, val) === keepMatches;
        });
        if (kept.length === parts.length) return false;
        url.search = kept.length ? "?" + kept.join("&") : "";
        return true;
    };
}

function dsDecodeQueryPart(text) {
    try { return decodeURIComponent(text.replace(/\+/g, " ")); } catch (e) { return text; }
}

// A uritransform value (`/regex/replacement/flags`) as a function that rewrites a URL object's
// path, query and fragment; the origin never changes. An empty regex means the rule's own
// pattern (`ruleRegex`). `\/` in the regex or replacement is a literal slash.
function dsUriTransformer(value, ruleRegex) {
    var parts = dsSplitSlashDelimited(value);
    if (!parts) return null;
    var re;
    try { re = new RegExp(parts[0] || ruleRegex, parts[2]); } catch (e) { return null; }
    var replacement = parts[1].replace(/\\\//g, "/");
    return function (url) {
        var origin = url.origin;
        var tail = url.href.slice(origin.length);
        var next = tail.replace(re, replacement);
        if (next === tail) return false;
        if (next.charAt(0) !== "/" && next.charAt(0) !== "?" && next.charAt(0) !== "#") next = "/" + next;
        url.href = origin + next;
        return true;
    };
}

// `/a/b/c` → ["a", "b", "c"], where an escaped `\/` doesn't split. Null unless the value starts
// with `/` and has exactly three sections.
function dsSplitSlashDelimited(value) {
    if (value.charAt(0) !== "/") return null;
    var parts = [];
    var cur = "";
    for (var i = 1; i < value.length; i++) {
        var c = value.charAt(i);
        if (c === "\\" && i + 1 < value.length) { cur += c + value.charAt(i + 1); i++; continue; }
        if (c === "/") { parts.push(cur); cur = ""; continue; }
        cur += c;
    }
    parts.push(cur);
    return parts.length === 3 ? parts : null;
}
