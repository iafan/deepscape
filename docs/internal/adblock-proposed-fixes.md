# Ad-block proposed fixes

Diagnosed from a live test on **e.mail.ru** (Mail.ru webmail) with the RU AdList
(runet) list installed. Two independent bugs, found via `~/.deepscape/debug.log`
and the filter lists in `~/.deepscape/adblock-rules/`.

## Symptoms

- First page load still shows ads. After a reload, the layout breaks badly
  (misaligned icons, collapsed columns).
- The same RU AdList works correctly in Chromium's uBlock Origin, so the lists
  themselves are fine — the bugs are in Deepscape's engine.

Relevant debug.log excerpt from the failing run:

```
15:55:56.287: AdBlockManager: tier-2 scripts built — cosmetic=4292 scriptlet=3810
15:55:58.705: AdBlockManager: failed to compile chunk 2: The operation couldn’t be completed. (WKErrorDomain error 6.)
15:55:58.745: AdBlockManager: failed to compile chunk 3: The operation couldn’t be completed. (WKErrorDomain error 6.)
15:55:58.745: AdBlockManager: ready — 2 list(s) compiled from 10 file(s) — block=147315 except=3780 hide(tier1)=36003 tier2=8102 unsupported=2947 regexErrors=78 ...
```

---

## Bug A — broken layout: `#@#` exceptions can't cancel tier-1 hides

### Root cause

Element-hiding filters are split across two tiers:

- A domain-scoped **plain** hide (`e.mail.ru##.advert-column`) →
  `requiresInjectedEngine == false` → compiled into a **tier-1** WebKit
  `css-display-none` content-rule-list.
- Its **un-hide** exception (`e.mail.ru#@#.advert-column`) →
  `requiresInjectedEngine == true` → **tier-2** injected JS engine.

`adblock-cosmetic.js:26` removes un-hidden selectors from the tier-2
`hideSelectors` set only. It has **no way to un-hide an element that WebKit is
force-`display:none`-ing via a tier-1 rule.** So the exception is silently dropped.

Classification is confirmed in `FilterRuleParser.swift`:

```swift
var requiresInjectedEngine: Bool {
    kind != .hide || (!includeDomains.isEmpty && !excludeDomains.isEmpty)
}
```

### Why it breaks e.mail.ru specifically

The RU list carries a **hide + un-hide + restyle** trio for the mail layout:

```
e.mail.ru,octavius.mail.ru###app-canvas .layout__overflow-container > .advert-column     ← hide     (→ tier-1)
e.mail.ru,octavius.mail.ru#@##app-canvas .layout__overflow-container > .advert-column     ← un-hide  (→ tier-2)
e.mail.ru,octavius.mail.ru##.advert-column:style(width: 0 !important)                     ← restyle  (→ tier-2)
e.mail.ru,octavius.mail.ru##...layout[...]:style(grid-template-columns: 232px 1fr 0 0 !important)   ← grid reflow (→ tier-2)
```

Same pattern for `> .slot` and `.letter-list-item-adv`.

uBO's flow: the `#@#` cancels the hide (element stays in the DOM), then `:style()`
shrinks the ad column to zero width and rewrites the grid tracks → clean reflow.

Deepscape's flow: the hide wins in tier-1, the un-hide is dropped, so
`.advert-column` / `.slot` are `display:none`. The grid loses its tracks and the
`:style(grid-template-columns: …)` reflow can't compensate → misaligned layout.

This is **list-independent** — both the ABP and uBO-only RU builds carry the
hide+unhide pair — which matches the observation that the breakage looked
identical before and after swapping lists.

### Proposed fix — exception-aware tier routing

At convert time, pre-scan for all `#@#` exception selector bodies, then **promote
any positive `.hide` whose body matches an exception into tier-2**, where
`adblock-cosmetic.js` already resolves un-hide + `:style()` correctly per-domain.

- Matching is by selector-body string equality — exactly how `#@#` cancellation
  works in uBO, so no false promotions.
- Over-inclusive only in the harmless direction: a promoted hide is still applied
  correctly in tier-2 (which filters by host); worst case is a small perf cost, no
  correctness loss.

**Invariant to preserve:** `ContentBlockerConverter.convert()` and
`ContentBlockerConverter.tier2Cosmetics(text:)` deliberately share
`requiresInjectedEngine` so the full-compile path and the tier-1-cache-restore
path can never disagree about what's in tier-2 (see comment at
`ContentBlockerConverter.swift:133`). **Both** paths must run the same two-pass
exception-body collection — otherwise a tier-1 cache hit would restore tier-2
*without* the promoted hides, and the bug would reappear only on cached launches.

Files:
- `Deepscape/AdBlock/ContentBlockerConverter.swift` — two-pass convert; promote
  matching hides to `tier2`.
- `Deepscape/AdBlock/ContentBlockerConverter.swift` (`tier2Cosmetics(text:)`) —
  mirror the same exception-body pre-scan.
- No change needed in `adblock-cosmetic.js` (line 26 already handles the un-hide).

---

## Bug B — ads still show on first load

Two effects stack.

### B1 — half the block rules never compile

`maxEntriesPerList = 50_000` (`AdBlockManager.swift:39`) sits at WebKit's practical
NFA ceiling. The tail chunks concentrate the `css-display-none` hide entries, each
with a `.*` `urlFilter` that is very expensive in the compiled NFA, tipping chunks
2 & 3 over the limit → `WKErrorDomain error 6` (`WKErrorContentRuleListStoreCompileFailed`).

Result: only 2 of 4 lists load → **~half of the 147k block rules are silently
dropped**, so many ads get through.

**Fix:**
- Lower `maxEntriesPerList` to ≈25,000 so every chunk compiles.
- Better: split the `css-display-none` hide entries into their own list(s) so the
  `.*` entries don't share an NFA budget with the network-block rules. The block
  rules use real `urlFilter` patterns and pack far more densely than the `.*`
  hides.
- Log a warning when any chunk fails so this regresses loudly rather than silently.

### B2 — first navigation runs unprotected

The compile finishes (`15:55:58.7`) *after* the page has already committed
(`15:55:55.8`). WKUserScripts and content-rule-lists only apply from the next
navigation, so the very first page load has neither tier active — hence "first
load shows ads, reload is (partly) blocked."

**Fix options (pick one):**
- Pre-warm: persist the compiled lists across launches (they're already keyed by
  content hash) and register them before the first tab navigates — a warm cache
  should be ready well before first paint.
- Or gate the first browser navigation until the initial compile completes (adds
  latency to the first load; less desirable).
- At minimum, `refreshRegisteredControllers()` already re-applies on completion —
  a soft auto-reload of tabs that navigated before the engine was ready would make
  first-load protection reliable without blocking.

---

## Suggested order

1. **Bug A** first, in isolation — confirms the layout renders cleanly on
   e.mail.ru before touching the compile pipeline.
2. **Bug B** next — restores full network blocking (B1) and first-load coverage (B2).

Recompile after each change; test in-app on e.mail.ru before committing.
