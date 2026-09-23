---
name: check-libghostty
description: Check the upstream libghostty checkout for changes worth rebuilding GhosttyKit.xcframework for. Use when the user asks to fetch/update/check libghostty or Ghostty, or asks whether it's worth rebuilding the framework. Runs scripts/check-ghostty.mjs, which fetches origin and reports the commits new since the last check plus the cumulative delta since the built commit, and gives a verdict that ignores Linux/GTK/OpenGL/CI/docs churn (irrelevant to Deepscape's macOS embedding) while flagging C-API and shell-integration changes that may require Swift-side work.
---

# Check libghostty for relevant changes

Deepscape embeds libghostty on macOS via its **C API** (`include/ghostty.h`) and the
**embedded apprt** (`src/apprt/embedded.zig`), rendered with **Metal**. Most upstream
commits are Linux/GTK, OpenGL, iOS, translations, CI, or docs — none of which change the
binary Deepscape actually ships. This skill decides whether a fetch brings anything that
warrants the (~135 MB, several-minute) `zig build` + reinstall in
`docs/internal/building-ghostty-framework.md`.

The `ghostty/` checkout lives at the project root and is gitignored. If it's missing,
there's nothing to check — point the user at the **Fresh clone** section of that doc.

## Procedure

From the project root:

```sh
node scripts/check-ghostty.mjs
```

It fetches `origin`, then reports two ranges:

- **New since last check** (`refs/deepscape/checked..origin/main`): commit list, relevant
  files, full C-API/embed hunks, shell-integration and overlay-dependency stats. Review this
  in detail — it's the only part not seen in an earlier check.
- **Cumulative since built commit** (`refs/deepscape/built..origin/main`), printed only
  when it differs: stats only. This range is what a rebuild would bring in. Base the verdict
  on it: a change reviewed in an earlier check still counts until the framework is rebuilt.

Plus whether every `ghostty-ext/patches/*.patch` still applies to `origin/main`.

Both markers are local refs in the gitignored checkout:

- `refs/deepscape/built` — the commit the installed framework came from, recorded by
  `build-ghostty.mjs` after a successful install. Until a build records it, the script uses
  `HEAD` and says so.
- `refs/deepscape/checked` — the last commit reviewed. The script initializes it at the built
  commit when missing (or when it's no longer between the built commit and `origin/main`) and
  moves it to `origin/main` at the end of every run, so the next run reviews only newer
  commits.

Pass `--no-mark` to leave `checked` in place, `--no-fetch` to skip the fetch.

For an overall summary from a specific point — e.g. the user asks what changed since the
framework Deepscape ships, or since some upstream commit/tag — pass `--since <rev>`, where
`<rev>` is a name under `refs/deepscape/` (`--since built`, `--since checked`) or any git
revision. The detailed section then covers `<rev>..origin/main` instead of the last-checked
range, and the `checked` marker is left untouched (moving it would mark as reviewed any
commits between the marker and `<rev>`). Report it the same way, with "since `<rev>`" in
place of "since the last check".

The path excludes and the overlay dependencies (parsed from `ghostty-ext/README.md`) live in
the script. The excludes are a denylist on purpose: an unfamiliar new path shows up as
"relevant" rather than being silently dropped. If a relevant path is clearly another
platform's (e.g. a non-embedded `src/apprt/` backend, a Windows/win32 path), note it but lean
toward rebuilding when unsure — and offer to add it to the script's `irrelevant` list.

### Interpreting the sections

- **Relevant files** empty → all churn is Linux/other-platform/meta → **not worth
  rebuilding**. Non-empty → files that feed the macOS binary (core terminal, Metal renderer,
  font, config, input, os, the C API, the embed layer, shell integration, macOS build config)
  → **worth rebuilding**.
- **C API / embed layer** non-empty → warn that the Swift bindings (`TerminalApp.swift`,
  `TerminalView.swift`) may need updating; summarize the hunks so the user can judge.
- **Shell integration** non-empty → note that `resources/ghostty/shell-integration/` must be
  refreshed together with the framework (`build-ghostty.mjs` does it; see the doc's
  **Shell-integration resources**).
- **Overlay dependencies** non-empty → show the hunks around the APIs the overlay uses
  (`git -C ghostty diff <range> -- <file>`). A `FAILS:` patch must be regenerated before
  rebuilding (see `ghostty-ext/README.md`).

## Report format

Give a short verdict, then evidence:

- **Range**: built commit → `origin/main` (N behind), and N new since the last check.
- **Verdict** (from the cumulative range): one of *up to date* / *not worth rebuilding (all
  churn is Linux/GTK/CI/docs)* / *worth rebuilding* / *worth rebuilding — C API changed,
  Swift side may need updates*. If nothing is new since the last check, say so in one line
  and restate the standing verdict.
- The new commits as a compact list, tagged by area.
- The relevant-files stat (or "none"), and any API-critical / shell-integration callouts.
- Overlay status: dependencies changed or not, and whether every patch still applies.

Do **not** pull, merge, or rebuild on your own — report the verdict and let the user
decide (per project rules: don't change git state or run heavy builds unasked; moving
`refs/deepscape/checked` is the exception, since it only records what was reviewed). If they
say to proceed, run `node scripts/build-ghostty.mjs --pull` (see the **Update** section of
`docs/internal/building-ghostty-framework.md`).
