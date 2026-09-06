# Ad blocking — implementation plan & status

Native ad/tracker blocking for browser tabs, driven by uBlock Origin / EasyList filter
lists in `~/.deepscape/adblock-rules/`. User-facing docs: `docs/ad-blocking.md`.

## Architecture (two tiers, mirroring uBO/AdGuard on Safari)

- **Tier 1 — native (`WKContentRuleList`):** network request blocking, `@@` exceptions,
  generic element hiding. The only way to block subresources natively in `WKWebView` (the
  navigation delegate never sees them). `url-filter` must be a regex; WebKit's engine is very
  restricted (see below).
- **Tier 2 — injected JS engine (backend Swift + frontend JS):** procedural cosmetics and
  scriptlets a content rule list cannot express. Delivered via `WKUserScript` (bypasses page
  CSP), rule data over a `WKScriptMessageHandler`. **Not built yet.**

Applied to **browser tabs only** (`TabViewStore.swift:488`), never plugin/terminal surfaces.

## Status

### ✅ Implemented (Phase A — native tier)

Module in `Deepscape/AdBlock/`:
- `FilterPatternRegex.swift` — ABP pattern → WebKit regex (Apple's recommended algorithm).
- `SafariRegex.swift` — validates/repairs url-filters for WebKit's regex subset; drops the
  uncompilable ones (one bad entry fails the whole list).
- `FilterRuleParser.swift` — parses a filter line → network / cosmetic / unsupported, with
  full `$option` and cosmetic-marker classification.
- `ContentBlockerModels.swift` — Codable WebKit JSON models.
- `ContentBlockerConverter.swift` — parsed rules → WebKit entries; combines element-hiding
  selectors per domain scope; correct ordering; split-safe chunking (exceptions/`$important`
  duplicated into every chunk).
- `AdBlockManager.swift` — reads the folder off-main, content-hash cache (skips conversion on
  unchanged launches), compiles cached `WKContentRuleList`s, live-refreshes tabs on change,
  timing logs.
- Wiring: `WebView.createWebView(enableAdBlock:)`, started in `DeepscapeApp.swift`.
- Tests: `DeepscapeTests/AdBlockConverterTests.swift` (pipeline + SafariRegex).
- User docs: `docs/ad-blocking.md`.

Verified on the full default corpus (9 uBO lists, ~179k lines): converts in ~1.6s, 0 regex
errors, all chunks compile in WebKit.

### 🐛 Known bugs to fix next

**1. YouTube video does not load — over-blocking (HIGH PRIORITY, tier 1). ✅ FIXED.**
Root cause: `$ping` was mapped to WebKit's `raw` resource type. In ABP `$ping` means only
hyperlink-auditing / `sendBeacon` pings, but WebKit `raw` means **all XHR/fetch**. So
EasyPrivacy's `*$ping,third-party` (easyprivacy.txt) became "block ALL third-party
XHR/fetch", which killed `googlevideo.com/videoplayback` and `youtubei.googleapis.com` API
calls. `$other`/`$websocket` mapped to `raw` were wrong the same way.

Fix (applied) — WebKit supports narrow types natively (probed against `WKContentRuleListStore`
on macOS 26). `resourceTypeMap` in `FilterRuleParser.swift` now maps `ping`/`beacon`→`ping`,
`other`→`other`, `websocket`→`websocket`; `xhr`/`xmlhttprequest` stay `raw`. The three new
types were added to `CBResourceType` (and its `all` set, so `~type` complements include them).
Tests: `testPingMapsToPingNotRaw`, `testWebsocketAndOtherMapToOwnTypes`, `testXhrStaysRaw`.

| ABP option | current (wrong) | correct WebKit type |
|---|---|---|
| `xmlhttprequest` / `xhr` | `raw` | `raw` (unchanged — raw = XHR/fetch) |
| `ping` | `raw` | `ping` |
| `beacon` | `raw` | `ping` |
| `other` | `raw` | `other` |
| `websocket` | `raw` | `websocket` |
| `object` / `object-subrequest` | unsupported | unsupported (no WebKit type) |

WebKit-supported resource-type values (probe result): `document, image, style-sheet, script,
font, raw, svg-document, media, popup, ping, fetch, websocket, other, csp-report`.
NOT supported: `xmlhttprequest`, `beacon`, `object`.
Add a test asserting `*$ping,third-party` yields `resource-type:["ping"]`, and a matcher
regression that a `googlevideo.com/videoplayback` XHR is allowed on youtube.com.

**2. TechCrunch anti-adblock detection ("Disable your adblocker") — needs Tier 2/3.**
Confirmed from a uBO Lite log on the same page: uBO defeats it with **scriptlets** on
`techcrunch.com` (`set-constant`, `abort-current-script`, `trusted-click-element`) and a
`$redirect=noopjs` rule that swaps the detector script for a silent stub. We currently only
*block* the detector (detectable) or drop these rules:
- `$redirect` / `$redirect-rule` — **WebKit content rule lists have no redirect action at
  all.** Cannot be done in tier 1. Must be emulated in tier 2/3 (inject a neutered stub) or
  accepted as unsupported.
- Scriptlets (`##+js(...)`) — **Tier 3, not built.**
So this is expected until the scriptlet engine exists; not a tier-1 bug. (Verify our
`@@||jill.fc.yahoo.com/v1/client/js$script,domain=techcrunch.com` exception survives
conversion so we don't over-block beyond the detector.)

### 🔜 Next

**Phase B — Tier 2 cosmetic engine (procedural + domain-specific hiding).**
- Backend: index tier-2 cosmetic rules by host (`AdBlockManager.tier2Rules(forHost:)` stub
  exists); serve via a new `adblock` `WKScriptMessageHandler`. Note: tier-2 rules are only
  parsed on a cache **miss** today — the cache fast path skips conversion, so wire tier-2
  population (cache it, or parse lazily) when this lands.
- Frontend: `adblock-cosmetic.js`, injected `WKUserScript` at documentStart in an isolated
  content world; injects `<style>` for plain hides, runs a procedural matcher
  (`:has-text`, `:matches-css`, `:upward`, `:remove`, `:style`, …) under a `MutationObserver`.

**Phase C — Tier 2 scriptlets (`##+js(...)`).** Required for anti-adblock sites like
TechCrunch.
- Backend: parse `+js(name, args…)`, index by host, deliver via the same `adblock` handler.
- Frontend: `adblock-scriptlets.js` injected into the **page** content world at documentStart
  (needed to patch `window` globals). Framework + common scriptlets (`set-constant`,
  `abort-current-script`, `abort-on-property-read`, `trusted-click-element`, …), extensible;
  full uBO parity is ~200 scriptlets and ongoing. Consider emulating `$redirect=noopjs` here
  (neutralize the target script) since native redirect is impossible.

### Diagnostics / tooling (dev, in scratchpad — not committed)

- WebKit-linked CLIs used to isolate the above: single-rule compiler + bisection (find the
  entry that fails a list), regex-feature probe, resource-type probe, and an offline
  URL-matcher (given page + request, report block/allow and the matching rules). Worth
  reproducing as a `ds` debug subcommand or a checked-in dev tool, since `WKContentRuleList`
  blocking is otherwise opaque (WebKit reports nothing about what it blocks at runtime).

## WebKit regex subset (probed, for reference)

Supported: literals, `.` `*` `+` `?`, lazy `*?`/`+?`, `^` `$`, `[...]`/`[^...]`, `(...)` and
`(?:...)` groups, escaped literals. **Not** supported: alternation `|`, bounded quantifiers
`{n}`/`{n,m}`/`{n,}`, shorthand classes `\d`/`\w`/`\s`, lookaround, word boundaries `\b`.
`SafariRegex` substitutes `\d`→`[0-9]` etc. and drops anything still unsupported.
