// adblock-scriptlet-runner.js — runs the page's scriptlet rules.
//
// Concatenated last into the page-world script (see AdBlockUserScripts), after every file that
// adds to DS_SCRIPTLETS (adblock-scriptlets.js, adblock-hls-ad-skip.js), so each is registered
// before any rule runs.

var scriptletRules = dsApplicableRules(DS_ADBLOCK_RULES, DS_ADBLOCK_HOST).filter(function (r) {
    return r.kind === "scriptlet";
});
for (var i = 0; i < scriptletRules.length; i++) {
    var parsed = dsParseScriptlet(scriptletRules[i].body);
    if (!parsed || !parsed.name) continue;
    var fn = DS_SCRIPTLETS[dsResolveScriptlet(parsed.name)];
    if (!fn) { dsLog("unknown scriptlet", parsed.name); continue; }
    try { fn.apply(null, parsed.args); }
    catch (e) { dsLog("scriptlet failed", parsed.name, e); }
}
