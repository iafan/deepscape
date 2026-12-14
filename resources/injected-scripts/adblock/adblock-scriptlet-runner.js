// adblock-scriptlet-runner.js — runs the page's scriptlet rules.
//
// Concatenated last into the page-world script (see AdBlockUserScripts), after every file that
// adds to DS_SCRIPTLETS (adblock-scriptlets.js, adblock-hls-ad-skip.js), so each is registered
// before any rule runs.
//
// A `#@#+js(name, args…)` exception applying to this host keeps every scriptlet with the same
// name and arguments from running; `#@#+js()` keeps them all off, as in uBlock Origin. Both
// sides are compared by their parsed form, so an alias or a `.js` suffix on either side, or
// different spacing around the commas, still matches.

function dsScriptletKey(parsed) {
    return JSON.stringify([dsResolveScriptlet(parsed.name)].concat(parsed.args));
}

var applicableRules = dsApplicableRules(DS_ADBLOCK_RULES, DS_ADBLOCK_HOST);
var cancelledKeys = Object.create(null);
var cancelAll = false;
for (var x = 0; x < applicableRules.length; x++) {
    if (applicableRules[x].kind !== "scriptlet-exception") continue;
    var cancelled = dsParseScriptlet(applicableRules[x].body);
    if (!cancelled || !cancelled.name) cancelAll = true;
    else cancelledKeys[dsScriptletKey(cancelled)] = true;
}

var scriptletRules = cancelAll ? [] : applicableRules.filter(function (r) {
    return r.kind === "scriptlet";
});
for (var i = 0; i < scriptletRules.length; i++) {
    var parsed = dsParseScriptlet(scriptletRules[i].body);
    if (!parsed || !parsed.name) continue;
    if (cancelledKeys[dsScriptletKey(parsed)]) continue;
    var fn = DS_SCRIPTLETS[dsResolveScriptlet(parsed.name)];
    if (!fn) { dsLog("unknown scriptlet", parsed.name); continue; }
    try { fn.apply(null, parsed.args); }
    catch (e) { dsLog("scriptlet failed", parsed.name, e); }
}
