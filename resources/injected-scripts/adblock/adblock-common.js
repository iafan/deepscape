// adblock-common.js — shared helpers for both tier-2 engines.
//
// Concatenated (not imported — the two engines run in isolated content worlds and can't
// share globals) into adblock-cosmetic.js and adblock-scriptlets.js by AdBlockUserScripts.
// Runs inside their IIFE, alongside the embedded `DS_ADBLOCK_RULES` / `DS_ADBLOCK_HOST`.
//
// Each embedded rule is { kind, body, includeDomains, excludeDomains } (plus `rewrite` for a
// request rewrite) — the JSON encoding of Swift's InjectedRule. Plain domain entries are lowercased (punycoded) and `*`-prefixed
// (meaning "this domain and its subdomains"); regex entries stay `/…/`, matching the parser.

// A domain entry ("*example.com") matches `host` when host is that domain or a subdomain; a
// uBO regex entry ("/^www\.example[0-9]+\.com$/") when it matches the host.
function dsHostMatches(host, domainEntry) {
    var last = domainEntry.length - 1;
    if (last > 1 && domainEntry.charAt(0) === "/" && domainEntry.charAt(last) === "/") {
        return dsDomainRegex(domainEntry).test(host);
    }
    var d = domainEntry.charCodeAt(0) === 42 /* '*' */ ? domainEntry.slice(1) : domainEntry;
    if (!d) return false;
    if (host === d) return true;
    return host.length > d.length && host.slice(-(d.length + 1)) === "." + d;
}

// Regex domain entries, compiled once each; an invalid one never matches.
var dsDomainRegexes = {};
function dsDomainRegex(entry) {
    var re = dsDomainRegexes[entry];
    if (!re) {
        try { re = new RegExp(entry.slice(1, -1)); } catch (e) { re = /(?!)/; }
        dsDomainRegexes[entry] = re;
    }
    return re;
}

function dsAnyHostMatch(host, list) {
    for (var i = 0; i < list.length; i++) {
        if (dsHostMatches(host, list[i])) return true;
    }
    return false;
}

// The subset of `rules` that applies to `host`: excluded if any excludeDomains matches;
// otherwise included when includeDomains is empty (generic) or one of them matches.
function dsApplicableRules(rules, host) {
    var out = [];
    for (var i = 0; i < rules.length; i++) {
        var r = rules[i];
        var exc = r.excludeDomains;
        if (exc && exc.length && dsAnyHostMatch(host, exc)) continue;
        var inc = r.includeDomains;
        if (inc && inc.length && !dsAnyHostMatch(host, inc)) continue;
        out.push(r);
    }
    return out;
}

// A matcher for uBlock-style string-or-/regex/ arguments (used by cosmetics and scriptlets).
// "" matches anything; "/re/flags" is a regex; a leading "!" negates; otherwise substring.
function dsMakeMatcher(arg) {
    if (arg == null || arg === "") return function () { return true; };
    var negated = false;
    if (arg.charAt(0) === "!") { negated = true; arg = arg.slice(1); }
    var test;
    if (arg.length > 1 && arg.charAt(0) === "/") {
        var end = arg.lastIndexOf("/");
        if (end > 0) {
            try {
                var re = new RegExp(arg.slice(1, end), arg.slice(end + 1));
                test = function (s) { return re.test(s); };
            } catch (e) { /* fall through to substring */ }
        }
    }
    if (!test) {
        var needle = arg;
        test = function (s) { return String(s).indexOf(needle) !== -1; };
    }
    return negated ? function (s) { return !test(s); } : test;
}

function dsLog() {
    try {
        if (typeof console !== "undefined" && console.debug) {
            console.debug.apply(console, ["[ds-adblock]"].concat(Array.prototype.slice.call(arguments)));
        }
    } catch (e) { /* ignore */ }
}
