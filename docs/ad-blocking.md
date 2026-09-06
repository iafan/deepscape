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

Deepscape compiles the rules the first time it sees them (a few seconds for the full
default set, off the main thread so it never blocks the UI) and caches the compiled result
keyed by content hash. Later launches with the same lists load straight from that cache and
skip conversion entirely. **Edits are picked up live** — save a `.txt` and open tabs
refresh automatically; no restart needed. If the folder is missing or empty, ad blocking is
simply off.

Ad blocking applies to **browser tabs only**. Terminal and plugin-app surfaces are never
filtered.

## How it works

Blocking uses two tiers, mirroring how uBlock Origin / AdGuard work on Safari:

1. **Native content rules (tier 1)** — network request blocking, `@@` exceptions, and
   generic element hiding are compiled into WebKit content rule lists. This is the fast,
   in-process tier that stops the large majority of ads.
2. **Injected engine (tier 2)** — rules a content rule list cannot express (procedural
   cosmetics like `:has-text()`, and `##+js()` scriptlets) are handled by a small JavaScript
   engine injected into the page. *(Under development.)*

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

## Limitations

Some uBlock Origin features cannot be expressed in WebKit's native content blocker and are
handled by the injected engine (tier 2, in progress) or skipped:

- **Procedural cosmetics** (`:has-text()`, `:matches-css()`, `:xpath()`, `:upward()`, …) and
  **`##+js()` scriptlets** require injected JavaScript.
- **Network options with no WebKit equivalent** (`$redirect`, `$removeparam`, `$replace`,
  `$csp`, `$cookie`, …) are recognized and skipped rather than mis-applied.

Skipped rules never break a list — Deepscape logs a summary of what was converted and what
was skipped to `~/.deepscape/debug.log` on each compile, e.g.:

```
AdBlockManager: ready — 3 list(s) compiled from 9 file(s) — block=130195 except=2951 hide(tier1)=25033 tier2=5197 unsupported=2506 regexErrors=67 — read+convert 1650ms, compile 900ms, total 2600ms
```

On a later launch with unchanged lists this is instead a fast cache load:

```
AdBlockManager: ready — 3 list(s) from cache (9 file(s), unchanged) — total 120ms
```

`regexErrors` counts `/regex/` literals dropped because WebKit's regex engine can't compile
them (it supports no alternation, `{n}` quantifiers, `\d`/`\w`/`\s`, or lookaround).
