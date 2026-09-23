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
