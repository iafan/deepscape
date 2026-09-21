# Why `$redirect` rules are not supported

**Status:** intentionally unsupported. `$redirect` / `$redirect-rule` filter options are
recognized by the parser and **skipped** (see `docs/ad-blocking.md` → Limitations). A working
emulation was prototyped and then reverted for performance reasons documented below.

**TL;DR:** WebKit's content blocker has no redirect action, so `$redirect=noopjs` can only be
emulated from injected JavaScript. That emulation added **~4–5 seconds** to page load on
script-heavy sites (Reddit), because the engine is injected and run in *every frame*. We
traced the cost conclusively to the redirect engine, tried a leaner rewrite that did not help,
and concluded a JS-injection redirect is the wrong tool given the missing WebKit primitive.
Redirects are a marginal blocking gain (scriptlets already carry the anti-adblock fight — we
reach uBO-Lite parity without redirects), so the feature is shelved until it can be done
cheaply and re-justified with measurements.

## What `$redirect=noopjs` is

A uBlock Origin network option that **substitutes a harmless stub for a request** instead of
blocking it. `||host/detector.js$script,redirect=noopjs` serves an empty no-op script in place
of `detector.js`, so the load *appears* to succeed (fires `onload`, no error) while the real
script never runs. This is quieter than a hard block and is what defeats anti-adblock walls
that watch for a *failed* script load.

## Why it can't be done the normal way

| Blocker | Redirect mechanism | Per-page cost |
|---|---|---|
| uBO Lite (Chromium, MV3) | native `declarativeNetRequest` redirect action | zero — browser swaps the response at the network layer |
| Full uBO (Firefox/Chromium) | native `webRequest` redirect | zero |
| Safari content blockers | **impossible** — `WKContentRuleList` has only `block` / `css-display-none`; `$redirect` rules are dropped | — |
| **Deepscape** | **JS injection** — patch the page's `<script>` `src` so a matching URL is swapped for a `data:` stub before it loads | **the cost documented here** |

WebKit gives us no network-layer redirect primitive. Chromium's uBO Lite handles these same
lists fine precisely because it *has* that primitive and pays no page-side cost. Our emulation
is architecturally heavier by necessity.

## History

- **Tier-2 injected engine** (cosmetics + scriptlets) landed in commit **`d2e6624`**
  ("Add tier-2 injected ad-block engine (Phases B & C — complete)"). Validated at uBO-Lite
  parity in **`d23745f`** — **without** redirects.
- **`$redirect=noopjs` emulation was prototyped on top of `d2e6624` but never committed.** It
  lived only in the working tree and was **reverted on 2026-09-06** along with the temporary
  performance instrumentation used to diagnose it. There is therefore *no redirect commit* in
  history — this doc is the record.

The prototype added: `RedirectRule` (a JS-regex + domain scope) in the converter; a
`$redirect` branch in `FilterRuleParser`/`ContentBlockerConverter` routing those rules to
tier 2; a second page-world user script (`adblock-redirect.js`) that patched the script `src`
setter (and, in its first form, `Element.prototype.setAttribute`) to swap matching URLs for
`data:text/javascript,//`.

## The problem it introduced

Pages felt slow (a subjective "3–5 s before the page appears"). Measured on one Reddit
comment page, loaded alone, reopening the app each time:

| Config | Reddit load |
|---|---|
| ad blocking **off** (rules folder removed) | **1395 ms** |
| **tier-1 only** (network rules; 0 tier-2 JS) | **2170 ms** |
| + 69 `$redirect` rules | **4243 ms** |
| + 237 `$redirect` rules (full lists) | **6300–7878 ms** |

Tier-1 native matching costs a healthy ~0.8 s and is *not* the problem. Load time tracked the
**number of active `$redirect` rules**, and the redirect engine was the only thing that varied
with it.

## How we traced it (reproduce this way when revisiting)

Two pieces of temporary instrumentation (reverted; rebuild them to measure again):

1. **Swift navigation timing.** In `WebView.Coordinator`, record `Date()` in
   `didStartProvisionalNavigation` and log the elapsed at `didFinish`:
   `WebView: loaded <url> in <N>ms — adblock on (<L> list(s), <C> cosmetic + <R> redirect)`.
   This is the headline number and ties each load to the blocking state.

2. **Per-engine JS timing → `session.log`.** A `dsPerf(msg)` helper posts to a
   `WKScriptMessageHandler` named `adblockPerf`, **registered in both content worlds** (the
   page world for scriptlets/redirect, the isolated world for cosmetics); the Swift handler
   writes `sessionLog("AdBlock JS: \(body)")`. Each engine times its documentStart work with
   `performance.now()` and reports applicable-rule counts + setup ms; the cosmetic engine also
   reports cumulative `MutationObserver` cost up to the `load` event.
   - Note: WebKit quantizes `performance.now()` to **1 ms** (privacy mitigation), so sub-ms
     costs read as `0.0ms`. Fine for this scale of investigation.

**A/B method.** Move the rules aside to toggle blocking, reopen, compare:
```
mv ~/.deepscape/adblock-rules ~/.deepscape/adblock-rules.off   # off
mv ~/.deepscape/adblock-rules.off ~/.deepscape/adblock-rules   # on
```
`session.log` auto-clears on launch, so each reopen is a clean capture. Load the target site
**alone** to avoid tab-restore contention. Bisect rule categories by stripping lines from the
lists (`grep -vE '#[@$?%]{0,3}#'` removes cosmetics; `grep -vE 'redirect'` removes redirect
rules) into the rules folder, keeping originals aside.

**What the trace showed.**
- Every engine reported `setup ≈ 1 ms`. Our injected JS is *not* the cost by its own
  self-timing — so the cost is invisible to setup timing (it's upstream, in WebKit parsing/
  injecting the script per frame, or in ongoing runtime hooks during load).
- Stripping cosmetics did **not** help → not the cosmetic tier.
- Stripping `$redirect` rules (pure tier-1, zero tier-2 JS) dropped Reddit to **2170 ms** →
  tier-1 is fine; the **redirect engine is the cost**, scaling with rule count.
- Reddit injects the page-world script into **many iframes** (dozens of `AdBlock JS: redirect
  host=…` lines per load), each running the engine at documentStart.

## What we tried, and where we stopped

Leaner rewrite of `adblock-redirect.js`:
- Combined all applicable redirect patterns into **one** regex (one `.test()` per URL, not a
  loop over every rule).
- **Removed the global `Element.prototype.setAttribute` patch** — monkeypatching a hot
  built-in on `Element.prototype` deoptimizes every attribute write on the page (a JSC
  megamorphic-dispatch hazard), a real bug on React-heavy sites. Kept only the SCRIPT-scoped
  `src` setter.
- Disconnected the static-script `MutationObserver` at `DOMContentLoaded` (it's only needed
  during parse; dynamic scripts after that go through the `src` setter).

**Result: still ~7.9 s.** No material improvement. Combined with the ~1 ms setup times, this
points away from the engine's synchronous work and toward the **per-frame injection/execution
of the page-world script across Reddit's many frames** as the dominant cost — a hypothesis we
did **not** fully confirm before stopping. We stopped here and reverted.

## When it makes sense to revisit

Revisit only if all of these hold, and **measure at every step** with the instrumentation
above (target budget: **< ~100 ms added per page** on a heavy site like Reddit):

1. **There's real demand** — a site users care about is defeated *only* by `$redirect` and not
   by the scriptlets we already ship (`set-constant`, `abort-current-script`,
   `trusted-click-element`, …). Note we reached uBO-Lite parity **without** redirects, so this
   bar is high.
2. **A cheaper mechanism exists**, e.g.:
   - WebKit gains a redirect action for `WKContentRuleList` (unlikely, but it would make this
     free — do it natively then).
   - A network-layer interception path (a local proxy, or some future WKWebView hook) that
     redirects without per-frame JS.
   - A way to make per-frame injection cheap — e.g. inject the redirect engine **main-frame
     only** and accept that in-iframe ad loaders are missed, or gate injection to frames whose
     host actually has redirect rules (hard: the host isn't known at user-script install time).
3. **First confirm the per-frame-injection hypothesis** — before optimizing, prove where the
   invisible cost is (e.g. inject a deliberately huge no-op user script and see if load time
   rises with frame count; or measure with the engine present but its body an early `return`).
   If the cost is the injection itself, no amount of engine tuning will fix it and the feature
   should stay out.

Until then: `$redirect` rules are parsed and skipped, and that is the correct behavior.
