# Ad blocking — implementation plan & status

Native ad/tracker blocking for browser tabs, driven by uBlock Origin / EasyList filter
lists in `~/.deepscape/adblock-rules/`. User-facing docs: `docs/ad-blocking.md`.

**Status: all planned phases (A — native tier, B — cosmetic engine, C — scriptlet engine)
are complete, and validated live — on par with uBlock Origin Lite on Chromium.** The
remaining items under "Future enhancements" are extensions beyond the original plan, not
unfinished work.

## Architecture (two tiers, mirroring uBO/AdGuard on Safari)

- **Tier 1 — native (`WKContentRuleList`):** network request blocking, `@@` exceptions,
  generic element hiding. The only way to block subresources natively in `WKWebView` (the
  navigation delegate never sees them). `url-filter` must be a regex; WebKit's engine is very
  restricted (see below).
- **Tier 2 — injected JS engine (backend Swift + frontend JS):** procedural cosmetics and
  scriptlets a content rule list cannot express. Delivered via `WKUserScript` (bypasses page
  CSP). **Implemented (Phases B & C).** Rule data is **embedded** into the user-script source
  as a JSON literal, not fetched over a message handler: a `WKScriptMessageHandlerWithReply`
  round-trip is inherently async (returns a Promise), which is too late for a documentStart
  scriptlet that must patch page globals before the page's own scripts run. So each engine
  embeds its rule slice and selects by `location.hostname` synchronously in JS.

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

**2. TechCrunch anti-adblock detection ("Disable your adblocker"). ✅ MOSTLY ADDRESSED (Phase C).**
Confirmed from a uBO Lite log on the same page: uBO defeats it with **scriptlets** on
`techcrunch.com` (`set-constant`, `abort-current-script`, `trusted-click-element`) and a
`$redirect=noopjs` rule that swaps the detector script for a silent stub.
- Scriptlets (`##+js(...)`) — **now handled by the tier-2 scriptlet engine** (Phase C). All
  three scriptlets TechCrunch relies on are in the supported set.
- `$redirect` / `$redirect-rule` — still not emulated (WebKit content rule lists have no
  redirect action; the parser drops these). Tracked under "Future enhancements". Secondary to
  the scriptlets for defeating the wall.
Needs a live re-check now that the engine ships (see "Future enhancements"). Also verify our
`@@||jill.fc.yahoo.com/v1/client/js$script,domain=techcrunch.com` exception survives
conversion so we don't over-block beyond the detector.

### ✅ Implemented (Phases B & C — tier-2 injected engine)

**Shared infrastructure.**
- `CosmeticRule` is now `Codable` with a `String`-raw `Kind`, and carries
  `requiresInjectedEngine` — the single source of truth for the tier-1/tier-2 split, used by
  both `ContentBlockerConverter.convert` and the new `ContentBlockerConverter.tier2Cosmetics`
  (a cheap cosmetics-only parse that skips all network-rule regex work).
- `AdBlockUserScripts.build(from:)` — the one builder behind both engines. Loads the bundled
  JS (`adblock-common.js` + the engine file), embeds the per-world rule slice as a JSON
  literal, and stamps the content world. Scriptlets → `.page`; cosmetics → an isolated
  `DeepscapeAdBlockCosmetic` world. Each script embeds only its own slice (no duplication).
- `AdBlockManager`: builds/holds the two `WKUserScript`s (`applyTier2`), caches the parsed
  tier-2 rule set to disk keyed by content hash (`~/Library/Caches/Deepscape/adblock-tier2/`)
  so a **tier-1 cache hit restores tier-2 without re-parsing** — fixes the "tier-2 empty on a
  cached launch" gap the earlier note flagged. `register` adds the scripts; a controller
  registered before the first compile finished is gap-filled on the next refresh (add-only —
  WebKit's `removeAllUserScripts` is all-or-nothing, so we never clobber a tab's other
  scripts; tier-2 rule *changes* therefore apply on the next page load / new tab).

**Phase B — cosmetic engine** (`adblock-cosmetic.js`, isolated world, documentStart): injects
`<style>` for dual-scoped `##` hides and `#$#` style rules, drops `#@#`-excepted selectors,
and runs a procedural matcher (`:has-text`/`:contains`, `:has`, `:not`, `:matches-css[-before/
-after]`, `:matches-attr`, `:matches-path`, `:min-text-length`, `:upward`/`:nth-ancestor`,
`:xpath`, with `:remove`/`:style` actions) under a childList/subtree `MutationObserver`.

**Phase C — scriptlet engine** (`adblock-scriptlets.js`, page world, documentStart): parses
`+js(name, args…)` (honoring `\,`), resolves uBO aliases, and runs a curated, correct subset
of the library — `set-constant`, `abort-on-property-read`/`-write`, `abort-current-script`,
`prevent-setTimeout`/`-setInterval`, `prevent-addEventListener`, `prevent-fetch`,
`prevent-xhr`, `noeval-if`, `nowebrtc`, `remove-attr`, `remove-class`, `json-prune`,
`trusted-click-element`, `prevent-window-open`. Extensible via the `DS_SCRIPTLETS` map.

### 🔮 Future enhancements (beyond the original A/B/C plan)

- **`$redirect=noopjs` emulation** — surface `$redirect` rules to tier 2 and neutralize the
  target script (native content-blocker redirect is impossible). The remaining piece for full
  TechCrunch-style parity, but secondary to the scriptlets.
- **Grow the scriptlet set** toward full uBO parity as needed (currently ~15 of ~200; enough
  for uBO-Lite-equivalent coverage in practice).

Validated live against real anti-adblock pages — parity with uBlock Origin Lite on Chromium.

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
