# Form-field autocomplete: implementation plan

Status: **Proposed · not started** · Last updated: 2026-09-20

Remember what the user typed into web form fields and suggest past values on later
visits — the plain-text-field equivalent of the address bar's URL history. Keyed by
origin + field, ranked by frequency/recency, stored in our own database.

## WebKit reality check: why we build this ourselves

There is **no public `WKWebView` API** for generic form-field input history that an
embedder can plug into. Safari has the feature, but it is driven by Safari-app-level
storage plus WebKit *private* SPI, none of which is reachable (or App-Store-safe) from a
public `WKWebView`:

- Safari's field-value memory rides on WebKit's `WebCore` autofill infrastructure through
  private form/input delegate hooks — `_WKInputDelegate` (`WKWebView._inputDelegate`,
  `willSubmitFormValues:`), `_WKAutoFillLoginCredentials`, `WebCore::AutofillElements`.
  All `_WK…` SPI behind private headers, subject to break between OS versions.
- The public HTML `autocomplete` attribute is readable, but the dropdown a page shows for
  `autocomplete="on"` is backed by the browser's own datastore. `WKWebView` ships with
  **no** generic-text-field store for embedders — there is no flag to turn on.
- Password AutoFill is wired up semi-automatically only on iOS (system credential
  provider). On macOS `WKWebView` even that is not provided to third-party apps the way it
  is in Safari.

So the datastore, capture, ranking, and suggestion UI are all ours. That is fine — it is
the same shape as URL history, we already own the DB, and it keeps us on public API only
with full control over encryption, per-profile isolation, and the sensitive-field
exclusion policy (the part with real user-harm risk).

Scope note: this covers **plain text field values only**. Passwords, credit cards, and
contact autofill are deliberately out of scope — different threat model, different storage
(Keychain), separate future effort.

## Architecture — mirror `URLHistoryStore`

The address-bar history is the template to follow (`URLHistoryStore.swift`,
`URLHistory.swift`), including its persistence shape: an in-memory cache is the source of
truth read synchronously, mutations set a dirty flag, and a periodic timer (plus a flush
at quit) writes changed rows. See `url-history-inefficient-memory-use.md` for the
in-memory-ranking trade-off we are consciously inheriting.

Files, matching the URL-history split so ranking stays a single source of truth and the
dumb view is previewable:

- **`FormFieldHistory.swift`** — Foundation-only model + protocols + pure ranker, so it
  compiles into both the app and `DeepscapePreview` (mirrors `URLHistory.swift`).
  - `FormFieldValue` — one remembered value: `fieldKey`, `value`, `addedAt`, `lastUsed`,
    `useCount`.
  - `FormFieldHistoryProviding` — read side: `suggestions(fieldKey:query:limit:) -> [FormFieldValue]`.
  - `FormFieldHistoryRecording` — write side: `record(fieldKey:value:)`,
    `removeValue(fieldKey:value:)`, `clear(origin:)`.
  - `FormFieldRanker` — pure prefix/substring + recency/frequency scoring, reusing the
    `weight × log(useCount + 1)` idea from `URLHistoryRanker`.
- **`FormFieldHistoryStore.swift`** — the SQLite-backed store on the shared `Database`
  connection (`data.db3`), mirroring `URLHistoryStore` line for line: `cache`, `dirtyKeys`,
  300s flush timer, `prepareForTermination()`. Wire `start()` / `prepareForTermination()`
  into the same launch/quit path as `URLHistoryStore`.
- **`FormAutofillBridge.swift`** — `WKScriptMessageHandler` + its `WKUserScript`, mirroring
  `NotificationAPIBridge` (`static let userScript`, `userContentController(_:didReceive:)`).
  Registered wherever the other bridges' user scripts are installed in `WebView.swift`.

### The field key

Key each value by a stable `fieldKey` so suggestions don't leak across sites or unrelated
fields:

```
fieldKey = origin + "\u{1F}" + fieldSignature
```

- `origin` = scheme + host + port (never the full URL — the same field on
  `/search?p=2` and `/search?p=3` is one field).
- `fieldSignature` = the input's `name`, falling back to `id`, falling back to a
  form-relative index. Include `type` so a `search` and a `text` with the same name stay
  distinct.

## Data flow

### Capture (injected user script → bridge → store)

1. A document-end `WKUserScript` (all frames) listens for `submit` on forms and, as a
   fallback for JS-driven forms that never fire a native submit, `change`/`blur` on
   eligible inputs.
2. On the event it collects `{ origin, fieldSignature, type, value }` for each eligible
   field and `postMessage`s the batch to `FormAutofillBridge`.
3. The bridge calls `store.record(fieldKey:value:)`, which bumps `useCount` + `lastUsed`
   (creating the entry on first sight) and marks the key dirty — exactly
   `URLHistoryStore.recordVisit`.

### Suggest (native, on focus)

Two options; **recommend the datalist round-trip** for a first cut (cheap, native
rendering, no overlay positioning to own), and revisit a native overlay if we want full
visual control:

- **Datalist injection:** on `focusin` the script asks the bridge (reply handler) for the
  top values for that `fieldKey`; the bridge queries `store.suggestions(...)`; the script
  populates a `<datalist>` bound to the input. Uses the platform dropdown look.
- **Native overlay:** render our own SwiftUI list positioned over the field, matching the
  address bar's `URLSuggestionsView`. Full control, but we re-implement caret/field
  positioning.

## Exclusion policy — the part that matters most

This is where Safari spends its effort, and where getting it wrong causes real harm. Never
capture:

- `type=password`, `type=hidden`, `type=file`.
- Any field with `autocomplete="off"`, `autocomplete="one-time-code"`, or an
  `autocomplete` token in the payment/credential families (`cc-*`, `current-password`,
  `new-password`).
- Fields whose `name`/`id`/`autocomplete` match a sensitive-name denylist:
  card/cc/cvv/cvc/ccv, ssn, `otp`/one-time/`2fa`/mfa, `pin`, security-answer patterns.
- Very long values (paste-a-paragraph textareas) above a length cap, and values that look
  like secrets (high-entropy, no whitespace, over N chars) as a backstop.

Do the exclusion check **in the injected script** (so a password value never crosses the
bridge at all) **and** re-check in the store as defense in depth.

## Privacy & isolation

- **No capture in privacy/ephemeral windows.** WebViews on a non-default (ephemeral) data
  store must not record — mirror how those sessions already keep credentials
  session-only (`WebView.swift`, `ephemeral` / `usesEphemeralStore`). The bridge should
  know the tab's session and drop records from ephemeral ones, the same guard URL history
  needs.
- **Per-profile.** Rows carry the profile the same way other `data.db3` stores scope theirs
  (see `Profile.swift`); a value saved under one profile must not suggest under another.
- **User control.** A settings toggle to disable form autofill entirely, and a way to
  delete a single suggestion (delete-from-dropdown, like the URL popup's `removeEntry`) and
  to clear all form history / per-origin (`clear(origin:)`).

## Schema

New table in the shared `data.db3`, created by `FormFieldHistoryStore.createSchema()` on
first launch (matches the `visits` table's style):

```sql
CREATE TABLE IF NOT EXISTS form_field_values (
    field_key  TEXT NOT NULL,          -- origin \u{1F} fieldSignature
    value      TEXT NOT NULL,
    added_at   INTEGER NOT NULL,
    last_used  INTEGER NOT NULL,
    use_count  INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (field_key, value)
);
CREATE INDEX IF NOT EXISTS idx_form_field_key ON form_field_values (field_key);
```

(If per-profile scoping isn't already implicit in the connection, add a `profile` column to
the key.)

Persistence mirrors `URLHistoryStore.flush()`: `INSERT … ON CONFLICT(field_key, value) DO
UPDATE SET last_used = excluded.last_used, use_count = excluded.use_count`, dirty rows only,
wrapped in one transaction.

## Open questions

- Per-field value cap and global row cap + eviction (URL history keeps everything; form
  values will accumulate faster — cap per `field_key`, evict least-recently-used).
- Whether to honor a page's own `<datalist>` (merge our suggestions vs. suppress ours when
  the page already offers a list).
- Cross-field generalization: should an `email` value learned on site A be offered on site
  B's `email` field? Safari does this for contact autofill; for our generic store, **no** —
  keep it origin-scoped to avoid surprising cross-site value leakage.

## Rollout

1. Model + ranker + store + unit tests (no WebView needed — same as URL history's
   testability win).
2. Bridge + user script behind a default-off setting; validate capture/suggest on a few
   real forms; harden the exclusion list.
3. Datalist suggestion UI; delete-one / clear-all controls; privacy-window and per-profile
   guards.
4. Flip default-on once the exclusion policy is validated against sensitive forms
   (payment, login, OTP).
