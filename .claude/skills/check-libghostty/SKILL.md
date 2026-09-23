---
name: check-libghostty
description: Check the upstream libghostty checkout for changes worth rebuilding GhosttyKit.xcframework for. Use when the user asks to fetch/update/check libghostty or Ghostty, or asks whether it's worth rebuilding the framework. Fetches origin, diffs the local checkout against origin/main, and reports a verdict that ignores Linux/GTK/OpenGL/CI/docs churn (irrelevant to Deepscape's macOS embedding) while flagging C-API and shell-integration changes that may require Swift-side work.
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

Run from the project root.

### 1. Fetch and measure distance

```sh
cd ghostty
git fetch origin
LOCAL=$(git rev-parse --short HEAD)
REMOTE=$(git rev-parse --short origin/main)
COUNT=$(git rev-list --count HEAD..origin/main)
```

If `COUNT` is 0, report that the checkout is up to date (`LOCAL` == `REMOTE`) and stop.

### 2. List the incoming commits

```sh
git log --oneline HEAD..origin/main
```

### 3. Split the changed files into relevant vs. irrelevant

Irrelevant to Deepscape's macOS build (exclude these paths). The remaining diff is the
**relevant** surface:

```sh
git diff --stat HEAD..origin/main -- . \
  ':(exclude).github/**' \
  ':(exclude)src/apprt/gtk/**' \
  ':(exclude)src/apprt/gtk-ng/**' \
  ':(exclude)src/renderer/opengl/**' \
  ':(exclude)po/**' \
  ':(exclude)dist/**' \
  ':(exclude)flatpak/**' \
  ':(exclude)snap/**' \
  ':(exclude)website/**' \
  ':(exclude)**/*.blp' \
  ':(exclude)**/*.md'
```

An **empty** result means every incoming commit is Linux/other-platform/meta churn →
**not worth rebuilding**. A non-empty result lists the files that actually feed the
macOS binary (core terminal, Metal renderer, font, config, input, os, the C API, the
embed layer, shell integration, macOS build config) → **worth rebuilding**.

The exclude list is a denylist on purpose: an unfamiliar new path shows up as "relevant"
rather than being silently dropped. If you see a path that's clearly another platform's
(e.g. `src/apprt/`something-non-embedded, a Windows/win32 path), note it but lean toward
rebuilding when unsure.

### 4. Flag API-critical and shell-integration changes

These need more than a rebuild — call them out explicitly:

```sh
# C API / embed layer — may require edits to TerminalApp.swift / TerminalView.swift
git diff --stat HEAD..origin/main -- 'include/**' 'src/apprt/embedded.zig'

# Shell integration — must refresh resources/ghostty/shell-integration together with the framework
git diff --stat HEAD..origin/main -- 'src/shell-integration/**'
```

If the C-API/embed diff is non-empty, warn that the Swift bindings may need updating and
show the actual hunks (`git diff HEAD..origin/main -- include/ghostty.h`) so the user can
judge. If shell integration changed, remind them to re-copy
`resources/ghostty/shell-integration/` (see the doc's **Shell-integration resources**).

### 5. Check Deepscape's overlay

Deepscape adds its own C APIs through `ghostty-ext/` (see its README). Diff the upstream
files listed under **Upstream dependencies** in `ghostty-ext/README.md`:

```sh
git diff --stat HEAD..origin/main -- <paths from ghostty-ext/README.md>
```

Then check that every patch still applies to `origin/main` without touching the checkout:

```sh
git worktree add --detach /tmp/ghostty-overlay-check origin/main
for p in ../ghostty-ext/patches/*.patch; do git -C /tmp/ghostty-overlay-check apply --check "$PWD/$p" || echo "FAILS: $p"; done
git worktree remove --force /tmp/ghostty-overlay-check
```

If a dependency changed, show its hunks around the APIs the overlay uses; if a patch fails,
say it must be regenerated before rebuilding.

## Report format

Give a short verdict, then evidence:

- **Range**: `LOCAL` → `REMOTE`, `COUNT` commits.
- **Verdict**: one of *up to date* / *not worth rebuilding (all churn is Linux/GTK/CI/docs)* /
  *worth rebuilding* / *worth rebuilding — C API changed, Swift side may need updates*.
- The incoming commits as a compact list, tagged by area.
- The relevant-files stat (or "none").
- Any API-critical / shell-integration callouts.
- Overlay status: dependencies changed or not, and whether every patch still applies.

Do **not** pull, merge, or rebuild on your own — report the verdict and let the user
decide (per project rules: don't change git state or run heavy builds unasked). If they
say to proceed, run `node scripts/build-ghostty.mjs --pull` (see the **Update** section of
`docs/internal/building-ghostty-framework.md`).
