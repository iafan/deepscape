# Form-field autocomplete: implementation plan

Status: **Proposed · not started** · Last updated: 2026-09-27

Remember what the user typed into web form fields and suggest past values on later
visits — the plain-text-field equivalent of the address bar's URL history. Keyed by the
field's identity across all sites (as Chrome and Firefox do; search fields stay per-site),
ranked by frequency/recency, stored in our own database, and shown in a native popup anchored
to the focused field.

Goal: **security on par with Chrome's form autocomplete.** The threat model below lists
each attack a hostile page can attempt and where the plan defends against it.

Scope: **plain text field values only**. Passwords, credit cards, and contact/address
autofill are out of scope — different threat model, different storage (Keychain), separate
future effort.

## WebKit reality check: why we build this ourselves

There is **no public `WKWebView` API** for generic form-field input history. Safari's
feature is Safari-app storage driven through WebKit *private* SPI; `WKWebView` ships with
no generic text-field store and no flag to enable one. The page's `autocomplete` attribute
is readable, but the dropdown it implies is backed by the browser's own datastore.

The private route exists: `_WKInputDelegate` (`WKWebView._inputDelegate`) reports native form
submissions via `_webView:willSubmitFormValues:userObject:submissionHandler:`, and it is what
Safari uses. Deepscape is distributed outside the App Store and already calls a few private
selectors (`_webProcessIdentifier`, `_printOperationWithPrintInfo:forFrame:`,
`_isPlayingAudio`, `_close`), so policy doesn't rule it out — but it only sees *native*
submissions (it misses JS-driven forms, which are most modern forms), gives no suggestion
UI, and can break between OS releases. It is not the primary path; see "Later" for using it as
an extra capture signal.

So the datastore, capture, ranking, and suggestion UI are ours, on public API: an injected
script in an **isolated content world** plus a native store and popup.

### Scope: cross-site, like Chrome and Firefox

Chrome's and Firefox's generic form history is keyed by the field's `name` **across all
sites**: an `email` value typed on one site is offered on every site's `email` field. Deepscape
does the same. Scoping by origin would make the feature nearly useless, because most fields
are filled once per site and a per-site history would rarely have anything to offer.

One exception: **search fields stay per-site** (see The field key). A query typed into one
site's search box is often the most revealing thing a user types, and offering it in every
other site's `q` field would put it on screen — and in screen shares — on unrelated sites.
Search history is also mostly useful on the site where it was typed.

Cross-site keying is safe only together with the rules in the threat model — above all, that
**suggestions never enter the DOM** and that **only values the user actually typed are
recorded**.

## Threat model

The attacker is a hostile page (or a hostile script on an otherwise normal page). It controls
the DOM, can position elements anywhere, can dispatch synthetic events, can set field values
from JS, and can ask the user to click or type. It cannot reach the isolated content world or
draw over native UI.

| Attack | Defense (section) |
| --- | --- |
| Call the bridge directly to enumerate saved values or plant new ones | Isolated content world (Trust boundary) |
| Read suggestions without the user choosing one (DOM scraping, preview text) | Suggestions never enter the DOM; no in-field preview (Trust boundary, Suggest) |
| Name a field `email` and harvest the value into a hidden/offscreen field | Popup only on a visible, user-focused field; fill re-validates the target (Suggest) |
| **History poisoning**: set `email.value = "attacker@…"` from JS and submit, so the value is offered on every site | Only values the user typed are recorded (Capture) |
| Capture a password through a "show password" toggle (`password` → `text`) | Fields ever seen as `type=password` are excluded for good (Exclusion policy) |
| **Double-clickjacking**: bait a double-click / rapid click so the second click lands on a suggestion that just appeared | Popup ignores selection input for 500ms after it appears or moves (Suggest) |
| Synthetic `keydown`/`click` to highlight and select a row, or to fake a submit | Every acted-on event must be `isTrusted` (Trust boundary) |
| Move focus between show and select (e.g. to a hidden field on keydown), or select after a navigation | Fill re-validates the target; popup sessions carry an id (Suggest) |
| Display spoofing via bidi-override / control characters in stored values | Control characters rejected at capture, bidi neutralized at display (Exclusion policy, Suggest) |
| Resource abuse: thousands of fields, focus spam | Per-commit and per-value caps, request throttling (Trust boundary) |
| Forensic recovery of deleted values from the database file | `secure_delete`, `VACUUM` after clear-all, `0600` file (Storage) |
| Private-window input leaking to disk | Private tabs suggest but never save (Privacy & isolation) |

## Architecture

The address-bar history is the template (`URLHistory.swift`, `URLHistoryStore.swift`,
`URLSuggestionsView.swift`, `URLBarView.swift`), including its persistence shape: an
in-memory cache is the source of truth read synchronously, mutations mark keys dirty, and a
periodic timer (plus a flush at quit) upserts dirty rows. See
`url-history-inefficient-memory-use.md` for the in-memory trade-off; form history
inherits it but bounds it with per-field caps (see Schema).

### Files

- **`FormFieldHistory.swift`** — Foundation-only model, protocols, and pure ranker, so it
  compiles into both the app and `DeepscapePreview` (mirrors `URLHistory.swift`).
  - `FormFieldValue` — one remembered value: `fieldKey`, `value`, `addedAt`, `lastUsed`,
    `useCount`.
  - `FormFieldHistoryProviding` — read side:
    `suggestions(fieldKey:query:limit:) -> [FormFieldValue]`.
  - `FormFieldHistoryRecording` — write side: `record(fieldKey:value:)`,
    `removeValue(fieldKey:value:)`, `clearAll()`.
  - `FormFieldRanker` — prefix-of-value beats word-prefix beats substring, weighted by
    `log(useCount + 1)` with recency as tie-break (same idea as `URLHistoryRanker`).
  - `FormFieldExclusion` — the pure sensitive-field / sensitive-value predicates and the
    per-type value filter the bridge re-checks (see Exclusion policy). The injected script
    carries its own copy of the rules; this is the native backstop.
- **`FormFieldHistoryStore.swift`** — SQLite-backed store on the shared `Database` connection
  (`data.db3`), same shape as `URLHistoryStore`. `start()` / `prepareForTermination()` are
  wired next to `URLHistoryStore`'s in `AppDelegate`.
- **`FormAutofillBridge.swift`** — a `WKScriptMessageHandlerWithReply` plus its
  `WKUserScript`, registered in its own **isolated `WKContentWorld`** the way
  `HintNavigation` and `ThemeStylesheet` are (`static let world`, handler and script both in
  that world). Owns the per-web-view popup controller and the popup session state.
- **`form-autofill.js`** — the injected script (loaded via `JSPreprocessor.loadScript`, like
  the other bridges).
- **`FormSuggestionsView.swift`** — the dumb popup list: ranked `FormFieldValue`s, highlighted
  index, colors, and `onHover` / `onSelect` closures. Previewable with a hardcoded provider,
  like `URLSuggestionsView`.

### Shared code to extract first (refactor, before the feature)

Two pieces would otherwise be copied line for line — extract them so there is one
implementation of each:

1. **Dirty-set persistence.** `URLHistoryStore` hand-rolls the flush timer, `isTerminating`
   guard, and "prepare upsert, bind each dirty row, one transaction" loop; a second store would
   duplicate all of it. Extract a small helper (e.g. `DirtyRowFlusher`: owns the timer and
   termination flag, and runs a caller-supplied per-row bind closure inside one transaction)
   and move `URLHistoryStore` onto it before `FormFieldHistoryStore` is written.
2. **The anchored suggestions panel.** `URLBarView`'s private `SuggestionsAnchor` holds the
   child `NSPanel` logic (borderless, non-activating, positioned and sized to an anchor rect,
   shown/hidden). Lift that into a reusable controller that takes a screen rect and any
   SwiftUI content, used by both the URL bar and the form popup. Either make the row view
   generic over a small `(title, subtitle)` row model or keep `FormSuggestionsView` as a
   sibling of `URLSuggestionsView`; the panel is the part worth sharing.

## Trust boundary

The injected script runs beside page scripts that may be hostile. Rules:

- **Isolated content world.** The script, its per-web-view config, and the message handler
  live in a dedicated `WKContentWorld`, so page JS can neither call the handler (to enumerate
  saved values or poison history) nor tamper with the script's globals or the DOM prototypes
  it uses (`getBoundingClientRect`, the `value` setter). DOM events still reach the isolated
  world, so focus/input/keydown/submit listeners work normally.
- **Only trusted events count.** Every event the script acts on — `input` for capture, the
  pointer/key event that makes focus user-initiated, intercepted keys, submit-like clicks and
  Enter — must have `event.isTrusted`. A synthetic event dispatched by the page is ignored.
  The one exception is the form's `submit` event, which is only a commit trigger and can
  commit nothing but values the user typed (see Capture).
- **Frame identity comes from native, never from JS.** Every decision that depends on
  which frame or site sent a message (the frame policy, the per-site key for search fields,
  private-tab gating) uses `message.frameInfo` and the bridge's own tab state, never the
  message body.
- **Frame policy.** v1 handles the main frame and same-origin subframes only —
  `WebFrameGuards.isAllowed(frameInfo, topURL:)` gates every message. Cross-origin frames
  (embedded payment/login widgets are the usual case) are ignored for both capture and
  suggest.
- **Suggestions never enter the DOM.** Values are rendered only in the native popup. The page
  sees a value only after the user picks it, at which point it is written into the field as if
  typed. No `<datalist>`, no attributes, no in-field preview while the user arrows or hovers
  through rows — nothing page scripts or analytics can read ahead of a choice.
- **Abuse caps.** A commit carries at most 50 fields; values over the length cap are dropped
  in the script; suggestion requests are throttled to one per animation frame per field, and
  the bridge drops messages beyond a small per-second budget per web view.

## The field key

The script sends a **field identifier** — the lowercased first stable one of:

1. `name`
2. `id`
3. a single field-purpose token from `autocomplete` (e.g. `email`, `username`, `tel`)

with control characters stripped. The bridge builds the key:

```
fieldKey = identifier                                 -- ordinary fields: cross-site
fieldKey = origin + "\u{1F}" + identifier              -- search fields: per-site
```

where `origin` is `frameInfo.securityOrigin` (scheme + host + port, normalised as in
`WebFrameGuards`). A field is a **search field** when it is `type=search`, has or is inside an
element with `role=search` (or a `<search>` element), or its identifier is one of `q`, `query`,
`search`, `s`, `keyword(s)`, `searchterm`, `search_query`. The script reports the flag; the
bridge alone supplies the origin.

The key has no `type`: sites disagree on whether an `email` field is `type=email` or
`type=text`, and splitting on type would halve the matches. Instead, suggestions are
**filtered by type** when shown: a `type=email` field is offered only values containing `@`,
`type=number` only numeric values, `type=tel` only phone-shaped values, and `type=url` only
URL-shaped values.

A field with **none** of these identifiers, or whose `name`/`id` looks machine-generated, is
**not captured**. Framework-generated ids (`:r3:`, `input-8123`, `mat-input-4`, UUID/hex runs)
change every page load, so keying on them produces a stream of single-use keys that never match
again. The script's "looks generated" test: contains `:`-delimited React ids, a trailing run of
≥3 digits after a separator, or a ≥8-char hex/UUID segment. A form-relative index is never used
as a key — it silently shifts when the page adds or reorders fields.

## Data flow

### Capture (isolated script → bridge → store)

Recording on `change`/`blur` would store typos, half-typed text, and forms the user abandoned.
Values are recorded only on a **submission** or a strong **submission-like signal**, and only
if **the user typed them**:

1. A document-start `WKUserScript` (all frames, isolated world) tracks eligible fields. For each
   field it keeps the value as of the last **trusted** `input` event (typing, paste, IME,
   dictation) — `lastUserValue`. A value filled from our own popup also sets `lastUserValue`,
   since the user chose it. Nothing is sent anywhere at this point.
2. The tracked fields of a form are **committed** (posted to the bridge as one batch) when any
   of:
   - the form fires `submit` (native submit and `requestSubmit()`);
   - a trusted Enter is pressed in one of its text fields;
   - a trusted click lands on a submit-like control in it (`button` without `type`,
     `type=submit`, `input[type=submit|image]`);
   - within a short window (~5s) after one of the two above, the page navigates
     (`pagehide`), changes its URL via the History API, or removes the form from the DOM —
     covering JS forms whose handler calls `preventDefault()` and submits over `fetch`.

   A form that is never committed is simply forgotten.
3. **Only user-typed values are sent** (Chrome's rule against history poisoning). A field is
   included only if its current value is non-empty, equals its `lastUserValue`, and differs
   from its `defaultValue`. A value the page set from JS — with or without the user typing
   first — is never recorded, so a page can't plant `attacker@…` into the cross-site `email`
   history. Accepted cost: fields whose value the page reformats after typing (input masks
   for phone numbers, dates) aren't recorded.
4. The bridge applies the trust and privacy gates, builds the `fieldKey`, re-runs
   `FormFieldExclusion`, and calls `store.record(fieldKey:value:)`, which bumps `useCount` +
   `lastUsed` (creating the entry on first sight) and marks the key dirty — as
   `URLHistoryStore.recordVisit` does.

Known gap: a page that submits with `form.submit()` fires no `submit` event, and the isolated
world can't patch the page world's `HTMLFormElement.prototype.submit`. The click/Enter +
navigation signals usually catch these anyway; the rest are accepted.

### Suggest (native popup)

1. **When to ask.** On `focusin` of an eligible field, and on each trusted `input` while
   focused, the script asks the bridge (reply handler) for suggestions:
   `{ identifier, isSearch, type, query, rect }`, where `rect` is the field's
   `getBoundingClientRect()` in the frame's viewport. It only asks when:
   - the field is **visible**: non-zero rect inside the viewport, not `visibility:hidden`,
     not `opacity` ≈ 0 on it or an ancestor;
   - the focus is **user-initiated**: it follows a trusted pointer or keyboard event within
     ~1s. Focus set by the page's own `element.focus()` doesn't open the popup; the user's next
     keystroke or click in the field does.
2. **What to show.** The bridge applies the frame and exclusion gates, builds the `fieldKey`,
   queries `store.suggestions(fieldKey:query:limit:)`, applies the type filter, and shows /
   updates / hides the popup. An empty field with focus shows the top values (Chrome's
   behaviour); a query with no matches hides the popup. Values identical to what's already
   typed are dropped. Row text has bidi-override and isolate characters (U+202A–202E,
   U+2066–2069) neutralized and is truncated with an ellipsis, so a stored value can't render
   as something else.
3. **Positioning.** The rect is in CSS pixels; convert to the web view's coordinates by
   scaling with `pageZoom` (and `magnification`), then to screen coordinates, and anchor the
   panel below the field (above it if there's no room). For a same-origin subframe the script
   adds the frame's offset by walking `window.frameElement`. The popup hides on scroll, resize,
   blur, tab switch, and window move rather than tracking the field.
4. **Early-input guard (double-clickjacking).** The popup appears at a spot the page chose, so
   a page can bait a double-click or rapid clicking whose second click lands on the first row
   before the user has seen it. For **500ms** after the popup appears or moves, it ignores all
   selection input — clicks, hover highlight, ↑/↓, Enter. Keys in that window are not
   intercepted and go to the page as usual. This mirrors Chrome's ignore-early-clicks rule on
   its autofill popup.
5. **Keyboard.** The panel never becomes key — focus stays in the web view. While the popup is
   shown (and past the guard), the script's capture-phase `keydown` listener intercepts trusted
   ↑ / ↓ / Enter / Escape / Tab, calls `preventDefault()` + `stopPropagation()`, and forwards
   the key to the bridge, which moves the highlight, selects, or dismisses. Nothing is
   highlighted until the user presses ↓/↑ or hovers a row, so Enter only ever selects a row the
   user chose; Enter with no highlight is not intercepted, and the form submits as normal.
   Highlighting a row changes nothing in the page. The delete-highlighted gesture matches the
   URL popup's (`URLBarView.deleteSelectedSuggestion`) and calls `removeValue`.
6. **Filling.** Each popup is a **session** with an id, created when it opens for a specific
   element and ended on hide, navigation, or frame detach; a selection carrying a stale id is
   dropped. On selection the bridge calls back into the isolated world
   (`evaluateJavaScript(in: frame, in: world)`, as `HintNavigation` does) with the session id
   and the value. The script fills only if the session's element **is still
   `document.activeElement`, still visible, and still has the same identifier and type** —
   otherwise it does nothing (a page that moved focus to a hidden field on keydown gets
   nothing). It sets the value through the native `HTMLInputElement.prototype` `value` setter
   and dispatches `input` and `change` events (bubbling), so framework-controlled inputs (React
   etc.) register it. Picking a suggestion does **not** bump `useCount` — the subsequent
   submission records it, so a picked-then-abandoned value doesn't gain rank.

### Page-provided suggestions

If the field has its own `list` (`<datalist>`) or the page shows its own combobox
(`aria-autocomplete`/`role=combobox` on the input or an ancestor), **our popup stays hidden**
for that field: two dropdowns over one input fight each other for arrow keys. Capture still
applies.

## Exclusion policy

Getting this wrong causes real harm. Never capture from, and never suggest into:

- `type` other than `text`, `search`, `email`, `tel`, `url`, `number` (so never `password`,
  `hidden`, `file`, date/time pickers, etc.). `textarea` and `contenteditable` are out of scope
  for v1.
- **Any element that was ever `type=password`.** "Show password" toggles switch a password
  field to `type=text`, so the type at submit time can't be trusted. The script marks an
  element as a password field whenever it sees `type=password` on it — at focus, on input, and
  on a `type` attribute change (`MutationObserver`) — and the mark is permanent for that
  element.
- Any field with `autocomplete="off"`, `one-time-code`, or a token in the credential or payment
  families (`current-password`, `new-password`, `cc-*`).
- Fields whose `name` / `id` / `autocomplete` / `aria-label` / associated `<label>` text match
  a sensitive denylist: card/cc/cvv/cvc/ccv/expiry, iban/account/routing, ssn/tax/passport,
  `otp` / one-time / `2fa` / mfa / verification code, `pin`, password / passphrase / `pass` /
  `pwd` / `pw` / secret / token / api key, security question/answer.
- Values that look sensitive, regardless of field:
  - digit strings of 12–19 digits (spaces/dashes ignored) that pass the **Luhn check** —
    card numbers in a field named `field_17`;
  - high-entropy strings with no whitespace over ~20 chars (tokens, keys);
  - anything over a length cap (~200 chars);
  - anything containing control characters (C0/C1 other than space).

The script runs these checks **before** a value crosses the bridge, so a password or card
number never reaches native code; `FormFieldExclusion` re-checks in the bridge as defense in
depth. The exclusion list is validated against real login, payment, and OTP forms before the
feature is on by default (see Rollout).

## Privacy & isolation

- **Private tabs: suggest, never save.** A tab on the privacy profile gets the script and sees
  suggestions from the persistent store, but nothing it types is recorded. The guard mirrors
  URL history's `recordHistory = !profile.isEphemeral` in
  `TabViewStore.wireBrowserCoordinator`: the bridge is built with a `recordsHistory` flag
  from the tab's own `Surface.profileKind` (so it stays correct when the tab moves between
  windows), and drops every capture when it's false. Additionally, the script's per-web-view
  config (in the isolated world, out of the page's reach) tells it not to commit at all, so
  private input never crosses the bridge. Deleting a suggestion from a private tab is allowed —
  it's an explicit user action on stored data, not a trace of private browsing.
- **Profiles.** No `data.db3` store is scoped by profile today — `visits`, `permissions`, and
  `https_downgraded_hosts` are all global, and `.named` profiles share the default website data
  store. Form history follows suit for now. When named profiles ship, all these stores gain a
  `profile` column together; this is a cross-store change, not a form-history one.
- **App tabs.** Only browser tabs get the script — plugin/app web views are Deepscape's own UI,
  not user browsing.
- **User control.** A settings toggle to turn form history off, which disables both capture
  and suggestions. The user can delete one value from the popup or clear all form history
  from Settings. There is no per-site clear: ordinary values aren't tied to a site.
- **Logging.** `sessionLog` lines for this feature carry field keys and counts only, never
  values — including on error paths.

## Storage

- **At rest.** `data.db3` is plain SQLite. This matches Chrome (`Web Data` autocomplete table)
  and Firefox (`formhistory.sqlite`), which encrypt only passwords and cards; form history is
  not encrypted in either. Parity depends on the two items below.
- **Deleted means gone.** SQLite leaves deleted rows' bytes in free pages until reused, so a
  delete or clear would otherwise be recoverable from the file. `Database` enables
  `PRAGMA secure_delete = ON` on the shared connection (it zeroes freed content — this also
  covers URL history deletes), and `clearAll()` runs `VACUUM` afterwards.
- **File permissions.** `Database` creates `data.db3` (and its journal) with mode `0600` and
  tightens an existing file to `0600` at open; it is currently world-readable (`0644`).

## Schema

New table in the shared `data.db3`, created by `FormFieldHistoryStore.createSchema()` on first
launch (same style as `visits`):

```sql
CREATE TABLE IF NOT EXISTS form_field_values (
    field_key  TEXT NOT NULL,          -- identifier, or origin \u{1F} identifier for search fields
    value      TEXT NOT NULL,
    added_at   INTEGER NOT NULL,
    last_used  INTEGER NOT NULL,
    use_count  INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (field_key, value)
);
```

The composite primary key already indexes `field_key` as its leading column, so no separate
index is needed.

Persistence goes through the shared dirty-row helper (see "Shared code to extract first"):
`INSERT … ON CONFLICT(field_key, value) DO UPDATE SET last_used = excluded.last_used,
use_count = excluded.use_count`, dirty rows only, one transaction. Deletions write
immediately, as `URLHistoryStore.removeEntry` does, and `clearAll()` also empties the cache
and the dirty set so a pending flush can't write cleared rows back.

**Caps.** Form values accumulate faster than URLs, and cross-site keys like `email` collect
values from every site. Keep at most **50 values per `field_key`**, evicting the lowest-ranked
(oldest `last_used`, then lowest `use_count`) on insert, and expire values unused for
**180 days** at launch. Eviction removes from the cache and deletes the rows in the same pass.

## Open questions

- Whether to add `textarea` support later (bounded by the length cap) — useful for repeated
  short notes, risky for pasted content.
- A shared "Clear browsing data" screen (URL history + form history, by time range), as major
  browsers have. Deepscape has none today; v1 ships only the form-history clear in Settings.

## Rollout

1. **Refactor:** extract the dirty-row persistence helper (move `URLHistoryStore` onto it) and
   the anchored suggestions panel (move the URL bar onto it); enable `secure_delete` and `0600`
   on `data.db3`. No behaviour change; verify URL history and its popup still work.
2. **Model + ranker + exclusion + store**, with unit tests in `DeepscapeTests` for the ranker,
   `FormFieldExclusion` (including Luhn, control characters, and generated-id detection), the
   type filter, the search-field key, and caps/eviction.
3. **Bridge + isolated-world script, capture only**, behind a default-off setting. Log (field
   keys only) what gets recorded on a set of real forms; tune the submission signals and
   generated-id heuristic. Verify that JS-set values and show-password fields are never
   recorded.
4. **Native popup**: suggest, early-input guard, keyboard handling, session-checked fill,
   delete-one; page-datalist suppression; private-tab suggest-only; settings toggle and clear;
   user-facing docs in `docs/`.
5. **Security pass** against the threat-model table with hostile test pages: synthetic events,
   hidden-field focus switching, double-click bait, JS-set values, password toggles, bidi
   values.
6. **Default on** once the exclusion policy has been checked against sensitive forms (login,
   signup, payment, OTP, bank/tax) with nothing sensitive recorded.

## Later

- Ranking a value higher on the site where it was used. This needs a per-value record of
  the sites it was typed on, which would also make a per-site clear possible. Worth adding only
  if cross-site ranking proves noisy for generic keys like `name`.
- `_WKInputDelegate`'s `willSubmitFormValues` as an additional, page-unforgeable capture
  signal for native form submissions, behind a `responds(to:)` check, feeding the same
  commit path (still subject to the user-typed rule).
- Cross-origin iframes (would need per-frame offset plumbing from native, since the script
  can't walk a cross-origin `frameElement`).
