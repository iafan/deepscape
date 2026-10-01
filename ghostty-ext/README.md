# ghostty-ext — Deepscape's libghostty overlay

Upstream Ghostty only adds C APIs its own macOS app needs, so Deepscape-specific C APIs
live here and are compiled into `GhosttyKit.xcframework` by `scripts/build-ghostty.mjs`.
The script applies the overlay to `ghostty/` only for the duration of the build, so the
checkout stays pristine upstream.

| Path | Role |
| --- | --- |
| `src/` | Zig sources, copied to `ghostty/src/deepscape/`. `ext.zig` holds the `export fn`s. |
| `include/ghostty_deepscape.h` | C declarations, installed next to `ghostty.h` and added to the `GhosttyKit` module map. |
| `patches/*.patch` | Minimal edits to upstream files, applied in name order with `git apply --3way`. |

## Exports

- `ghostty_config_load_string` — load config from an in-memory buffer (the counterpart of
  `ghostty_config_load_file`). Relative paths are not expanded.
- `ghostty_deepscape_experimental` — the experimental patches compiled in (`renderer-health`),
  logged at launch so a session log names the build that produced it.
- `ghostty_deepscape_renderer_health` — **experimental**: a non-blocking snapshot of a
  surface's renderer (display-link call in progress and for how long, mailbox fill, time since
  the last mailbox drain), read by Deepscape's `TerminalWatchdog`. Backed by
  `src/renderer_health.zig` and `patches/0002-experimental-renderer-health.patch`, which
  brackets every `CVDisplayLink` stop/start/retarget and stamps each mailbox drain. See
  `docs/internal/libghostty-deadlock-issue.md`; drop both once upstream fixes the hang.

## Adding an export

1. Add the `export fn` to `src/ext.zig`, using only Ghostty's `pub` Zig APIs where possible.
2. Declare it in `include/ghostty_deepscape.h`.
3. Add its symbol to `extSymbols` in `scripts/build-ghostty.mjs`.
4. If it needs a new upstream dependency, add it to the list below.

Only add a patch when there's no way around changing upstream (e.g. making a private
function `pub`); every patch is a potential conflict on each libghostty update. To create
one, edit the file in `ghostty/`, `git -C ghostty diff <file> > ghostty-ext/patches/NNNN-name.patch`,
then `git -C ghostty checkout HEAD -- <file>`.

## Upstream dependencies

Upstream files the overlay patches or calls into. A libghostty update that touches any of
these may break the overlay. `scripts/check-ghostty.mjs` (the check-libghostty skill) reads the
backtick-quoted path at the start of each bullet below and flags changes to it:

- `src/main_c.zig` — patched to import `deepscape/ext.zig` (`0001-import-deepscape-ext.patch`)
- `src/config/Config.zig` — `Config.loadIter`
- `src/cli/args.zig` — `cli.args.LineIterator`
- `src/global.zig` — `global.alloc()`
- `src/renderer/generic.zig` — patched to add `deepscape_health` and bracket the display-link
  calls (`0002-experimental-renderer-health.patch`)
- `src/renderer/Thread.zig` — patched to stamp each mailbox drain (`0002-…`); `Thread.mailbox`
- `src/datastruct/blocking_queue.zig` — the mailbox's `len` and `data` fields, read unlocked
- `src/apprt/embedded.zig` — `Surface.core_surface`
- `src/Surface.zig` — `renderer`, `renderer_thread`
