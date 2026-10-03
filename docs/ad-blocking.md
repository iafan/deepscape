---
website-description: Block ads and trackers in browser tabs with uBlock Origin and EasyList filter lists.
---

# Ad Blocking

Deepscape can block ads and trackers in browser tabs natively, using uBlock Origin /
EasyList filter lists that you provide. Blocking runs inside WebKit's networking layer, so
requests are stopped before they load — there is nothing to configure per site.

## Setup

Drop one or more filter lists as `.txt` files into:

```
~/.deepscape/adblock-rules/
```

Any file ending in `.txt` is loaded (sorted by name and merged). These are ordinary uBlock
Origin / Adblock Plus filter lists — for example, download
[EasyList](https://easylist.to/) and the uBlock Origin filter lists and save them there:

```
~/.deepscape/adblock-rules/
  easylist.txt
  easyprivacy.txt
  ublock-filters.txt
```

For uBlock Origin's own lists, use the built versions that uBlock Origin itself downloads —
e.g. `https://ublockorigin.github.io/uAssets/filters/filters.min.txt` — not the raw
`filters.txt` from the uAssets repository. The raw files pull most of their rules in through
`!#include` lines, which Deepscape does not follow, so most of the list would be missing.

Deepscape compiles the rules the first time it sees them (a few seconds for the full
default set, off the main thread so it never blocks the UI) and caches the compiled result
keyed by content hash. Later launches with the same lists load straight from that cache and
skip conversion entirely. **Edits are picked up live** — save a `.txt` and open tabs
refresh automatically; no restart needed. If the folder is missing or empty, ad blocking is
simply off.

Ad blocking applies to **browser tabs only**. Terminal and plugin-app surfaces are never
filtered.

## Turning it on and off

Ad blocking is on by default and controlled by the **Block ads and trackers** toggle in
[Settings](ui-settings-window.md). (It is also simply off whenever the
`~/.deepscape/adblock-rules` folder is missing or empty, regardless of the toggle.)

Toggling the setting never reloads your open tabs on its own. Instead, each browser tab
whose current page was loaded under the old setting shows a small notice below its URL bar —
"Ad-block setting changed. Reload this page for it to take effect." — with a **Reload**
button and an **✕** to dismiss it. You can press Reload, dismiss the notice and keep
browsing, or reload the page yourself (⌘R or the context menu); any reload applies the new
setting to that tab and clears the notice. New tabs and new navigations always use the
current setting.

## How it works

Blocking uses two tiers, mirroring how uBlock Origin / AdGuard work on Safari:

1. **Native content rules (tier 1)** — network request blocking, `@@` exceptions, and
   generic element hiding are compiled into WebKit content rule lists. This is the fast,
   in-process tier that stops the large majority of ads.
2. **Injected engine (tier 2)** — rules a content rule list cannot express are handled by a
   small JavaScript engine injected into the page. It has two halves, injected at document
   start into two separate JavaScript worlds (a hard WebKit boundary, not a choice):
   - **Cosmetic engine** (isolated world) — procedural element hiding (`:has-text()`,
     `:upward()`, `:remove()`, …), `#$#` style injection, and `#@#` un-hiding. Isolated from
     the page so sites can't see or tamper with it.
   - **Scriptlet engine** (page world) — `##+js()` scriptlets, which must run in the page's
     own world to patch the globals the page reads (this is what defeats anti-adblock walls).

Tier-2 rules are matched to the page's hostname in the injected engine itself. Because the
engine is installed as a page user script, a change to your filter lists reaches tier-2 on
the **next page load** (already-open tabs keep their current tier-2 rules until reloaded);
tier-1 network/hiding rules still refresh live.

## Supported filter syntax

**Network rules** — fully supported:

- Address patterns: `||domain.com^`, `|https://…`, `…|`, `*` wildcards, `/regex/` literals.
- Options: `$script`, `$image`, `$stylesheet`, `$font`, `$media`, `$xmlhttprequest`,
  `$ping`, `$other`, `$websocket`, `$subdocument`, `$document`, `$popup`, and their
  `~negated` forms; `$third-party` / `$first-party`; `$domain=a.com|~b.com`; `$match-case`;
  `$important`.
- Exceptions: `@@||domain.com^` (whitelisting).

**Element hiding** — fully supported for plain CSS selectors:

- Generic: `##.ad-banner`
- Domain-scoped: `example.com,~sub.example.com##.ad`

**Procedural cosmetics** — handled by the tier-2 cosmetic engine:

- `:has-text()` / `:contains()`, `:has()`, `:not()`, `:matches-css()` (and `-before`/`-after`),
  `:matches-attr()`, `:matches-path()`, `:min-text-length()`, `:upward()` / `:nth-ancestor()`,
  `:xpath()`, with the `:remove()` and `:style()` actions.

**Scriptlets** (`##+js(...)`) — handled by the tier-2 scriptlet engine. A curated set of the
uBlock Origin scriptlets that matter most against anti-adblock and injected ads is supported
(with their common aliases): `set-constant`, `abort-on-property-read`/`-write`,
`abort-current-script`, `prevent-setTimeout`/`-setInterval`, `prevent-addEventListener`,
`prevent-fetch`, `prevent-xhr`, `noeval-if`, `nowebrtc`, `remove-attr`, `remove-class`,
`json-prune`, `json-prune-xhr-response` / `json-prune-fetch-response` (which strip ads from
the data a page loads — promoted posts from X's timeline, for example),
`trusted-click-element`, and `prevent-window-open`. Unrecognized scriptlets are
skipped (uBlock Origin ships 200+; this is a working subset, not full parity).

## Limitations

Some uBlock Origin features still have no equivalent and are skipped:

- **Network options with no WebKit equivalent** (`$redirect`, `$removeparam`, `$replace`,
  `$csp`, `$cookie`, …) are recognized and skipped rather than mis-applied. Note that
  `$redirect=noopjs`-style neutralization is not yet emulated in the scriptlet engine.
- **Scriptlets outside the supported set** above are skipped, as is a supported scriptlet
  whose rule adds a condition the engine can't check (such as `stackToMatch`).

Skipped rules never break a list — Deepscape logs a summary of what was converted and what
was skipped to `~/.deepscape/session.log` on each compile, e.g.:

```
AdBlockManager: ready — 3 list(s) compiled from 9 file(s) — block=130195 except=2951 hide(tier1)=25033 tier2=5197 unsupported=2506 regexErrors=67 — read+convert 1650ms, compile 900ms, total 2600ms
```

On a later launch with unchanged lists this is instead a fast cache load:

```
AdBlockManager: ready — 3 list(s) from cache (9 file(s), unchanged) — total 120ms
```

`regexErrors` counts `/regex/` literals dropped because WebKit's regex engine can't compile
them (it supports no alternation, `{n}` quantifiers, `\d`/`\w`/`\s`, or lookaround).
