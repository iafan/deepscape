# Writing Deepscape documentation

How to write and maintain the user documentation in `docs/user/`. Read this before adding or
editing a page.

## Where things live

```
docs/user/README.md            index: one line per section, nothing deeper
docs/user/<section>/README.md  section overview + "In this section" list of its pages
docs/user/<section>/<page>.md  one topic per page
docs/skill.md                  agent guide; symlinked as ~/.claude/skills/deepscape/SKILL.md — edit in place, never move
docs/webapi/                   developer reference (plugin apps, web APIs) the user pages point to
docs/toc.txt                   reading order of every page in user/ and webapi/
```

Sections: `layouts`, `look`, `browser`, `terminal`, `automation`, `apps`, `storage`, `technical`.

- A section's overview is its `README.md`, so GitHub shows it when the folder is opened.
- The top `docs/user/README.md` lists only sections, each with a one-line description. The pages of
  a section are listed only in that section's README, under `## In this section`.
- A new page is added to its section's "In this section" list.

## Reading order and "Next:" links

`docs/toc.txt` lists every page under `docs/user/` and `docs/webapi/` in reading order, indented to
show nesting. Each page ends with a `Next: [Title](link)` paragraph pointing at the following page;
the last page of each top-level sequence has none. These lines are generated — never write or edit
them by hand.

Whenever pages are added, removed, renamed or reordered:

1. Update `docs/toc.txt`.
2. Run `node scripts/docs-toc.mjs`. It reports pages missing from the TOC and TOC entries without
   a file, and rewrites every "Next:" line. `--check` only reports, and exits non-zero if anything
   is out of date.

A pre-commit hook (`.githooks/pre-commit`, enabled per clone with `git config core.hooksPath
.githooks`) runs the `--check` when a commit touches `docs/`, and blocks the commit until the TOC and
the "Next:" lines are in sync.

Write new pages without a "Next:" line; the script adds it. Keep a page's `# ` heading accurate —
it's the title the previous page's "Next:" link shows.

## Verify against the code, not the old docs

Older docs (`docs/*.md` outside `user/`) are often out of date. Before stating a behavior, check it:

- **Menus and labels** — `Deepscape/AppMenuBuilder.swift`, `WindowController+PaneTabMenu.swift`,
  `WindowController+ToolbarContextMenu.swift`. Use the exact item titles.
- **Settings** — `resources/settings/settings.json`: section `name`, setting `name`, `default`,
  `description`. Write a setting as **Settings → <Section> → <Setting name>** and give its default.
- **Leader keys** — `resources/keyboard/keyboard.json`.
- **Config fields** — `Deepscape/WindowConfig.swift`, `Deepscape/Pane.swift`.
- **`ds` commands** — `ds/*.swift` (help text and aliases).
- **Plugin apps** — `app/*/dist/manifest.json` and each app's README.
- **Files on disk** — `Deepscape/AppEnvironment.swift`.

When the code and a code comment or setting description disagree, trust the code and tell the user
about the mismatch. When something can't be confirmed from the code (for example, a default key
binding inherited from libghostty), say so to the user instead of presenting it as tested.

## How a page is built

Bring concepts up in the order a reader needs them. Never use a term before it's explained.

1. **The problem first.** Open with what the reader is trying to do and why the feature exists — in
   plain terms, before any mechanics. ("Web pages and terminal programs use a lot of keys for
   themselves… so Deepscape puts its commands behind a single combination.")
2. **The concept.** Define the thing in one or two sentences.
3. **How to set it up**, with the default stated.
4. **One concrete example**, as numbered steps the reader can follow, with what they'll see after
   each step. A small ASCII diagram helps for layouts.
5. **Details and variations** — edge cases, exceptions, related options.
6. **Reference last** — tables of keys, settings or fields go at the end, after the reader
   understands what they're for.

A section `README.md` follows the same order: the problem, the idea, (an example or diagram), then
`## In this section`, then any section-wide reference.

Smallest piece first when explaining a structure (tabs → groups → splits → nesting).

## Voice

Write like a clear, patient explainer — think Feynman: concrete, short sentences, one idea at a
time, examples before abstractions.

- **Describe; don't sell.** No marketing words: *seamless, powerful, effortless, instantly, simply,
  just, handy, at a glance, built to, little else, feel at home, to taste, on demand* (as a slogan).
- **Don't present ordinary behavior as a special feature.** For example, don't stress that tabs
  "never reload" when moved — say what happens only where it matters to a decision.
- **No "It's not X. It's Y."** and no "X isn't only… it's…" constructions. State what a thing is.
- **No unnecessary contrast clauses** ("…, not a website's login page") unless they prevent a real
  misunderstanding.
- Address the reader as *you*; use present tense; prefer active voice.
- Say *why* when a choice isn't obvious ("…so a stray click can't close them").
- Prefer the specific over the general: "a chat or mail client that has grown to several gigabytes"
  over "heavy tabs".

## Terminology

Use these terms consistently:

| Term | Meaning |
|---|---|
| **tab** | Holds one thing: a web page, terminal, plugin app, tab type selector, or a layout |
| **group** | A tab bar with its tabs |
| **split** | Groups placed side by side (**horizontal**) or stacked (**vertical**) |
| **pane** | A group's area within a split |
| **window menu / group menu / tab menu** | Right-click the window's top edge / an empty spot on a tab bar / a tab |
| **leader key**, shown as the leader key image (below) | ⌥ Esc by default; “[image] T” = leader key, then T |
| **command mode** | The state after pressing the leader key |
| **pinned tab** | A browser tab with a starting URL, or a terminal tab with a command |
| **project** | The folder a window belongs to when opened from `.deepscape/` with `ds open` |
| **tab type selector** | A blank tab offering Browser (B) / Terminal (T) / App (A) / Layout (L) |

### The leader key symbol

Deepscape’s menus show the leader key as an SF Symbol (a circle with its top half filled) that has
no glyph in most fonts, including GitHub’s. Never type the symbol into the docs; use this image,
always written exactly the same way — a root-relative path, so the snippet is identical in every
file:

```html
<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16">
```

In prose and tables: `**<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T**`, `| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⇧Z | … |`. Headings and the Settings label (**Settings →
Leader Key → Leader key combination**) keep the words.

On every page, the first use of the image gets a one-line explanation (“… is the leader key, ⌥ Esc
by default”) and a link to `layouts/keyboard-navigation.md`.

## Formatting

- **Bold** for UI labels exactly as shown (menu items, buttons, settings) and for keys in prose.
- *Italics* only for on-screen text that isn't a control (a placeholder message) or light emphasis —
  never for references to other pages.
- Settings paths: **Settings → Browser → Unwrap tracking URLs**. Menu paths: **Layout → Show Tree**.
- Keys: macOS symbols ⌘ ⌥ ⌃ ⇧ ⌫, combined without spaces (⌥⌘R). Leader key combinations: the image followed by the key (see above).
- Code font for file paths, JSON fields, commands, environment variables.
- Tables for reference material (keys, settings, fields); lists for steps and options.
- Wrap prose at about 100 characters.

## Cross-links

- Whenever a page refers to another topic ("see …"), make it a relative Markdown link with the
  target page's title: `see [Session file](../storage/session-file.md)`. Link sections with anchors
  (`../layouts/window-composition.md#a-tab-can-hold-a-layout`).
- Link the first mention of a concept that has its own page; don't repeat the explanation.
- After editing, check that every link and anchor resolves — a short script that walks
  `docs/user/**/*.md`, resolves each `](…)` and `<img src="…">` — relative to its file, or to
  the repository root when it starts with `/` — and matches anchors against the target's headings
  (lowercased, punctuation removed, spaces → hyphens).

## Typography

Rendered prose uses typographic punctuation: curly apostrophes and quotes (’ “ ”), em dashes (—)
and ellipses (…), written as the literal characters in Markdown. Code blocks, file names, JSON and
commands keep plain ASCII.

## Before finishing

- Every claim checked against the code (see above); mismatches reported to the user.
- Concepts in order: problem → concept → setup/default → example → details → reference.
- No marketing language, no "not X, it's Y".
- New pages listed in their section README and in `docs/toc.txt`, and `node scripts/docs-toc.mjs`
  run with no problems reported.
- Links and anchors verified.
- If behavior changed in code, the matching page in `docs/user/` (and `docs/skill.md`, if it
  concerns configs or `ds`) is updated in the same change.
