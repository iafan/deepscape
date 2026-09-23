# Loading Ghostty config from memory

**Status:** `ghostty_config_load_string` is available through Deepscape's libghostty overlay
(`ghostty-ext/`), and Deepscape loads its terminal config with it — no config files on disk. Upstream declined the API in
[ghostty-org/ghostty#14360](https://github.com/ghostty-org/ghostty/discussions/14360): they
add new C APIs only when the Ghostty macOS app needs them, and suggest embedders maintain
their own libghostty extensions.

## Problem

libghostty's upstream C API loads config only from files on disk, but Deepscape generates
its terminal config itself: `GhosttyConfigSync` renders
`resources/settings/ghostty.conf.template` for the light and dark variants. Going through
files meant writing them to `~/.deepscape` only to have `TerminalApp` read them straight
back, plus a file watcher to notice the rewrite.

## What upstream libghostty offers

C API (`ghostty/include/ghostty.h`, implemented in `ghostty/src/config/CApi.zig`):
`ghostty_config_new`, `_clone`, `_load_file`, `_load_default_files`,
`_load_recursive_files`, `_load_cli_args`, `_finalize`. None of them takes a string or
buffer, and there is no per-key setter.

The Zig side already supports loading from memory, but does not export it:

- `Config.loadFile` → `loadFsFile` → `loadReader(alloc, reader, path)`. `loadReader` takes any
  `std.Io.Reader`, and the upstream test `"handle bom in config files"` feeds it a fixed
  in-memory buffer. It is private (`fn`, not `pub fn`).
- `path` is used only to expand relative paths (`expandPaths(dirname(path))`) and to label
  diagnostics, so a virtual path works.
- Each parsed line is recorded in `_replay_steps` (`parseManuallyHook`), so conditional-state
  rebuilds (e.g. `theme = light:X,dark:Y`) behave the same as for a file.

## Implementation

`ghostty-ext/src/ext.zig` exports:

```c
void ghostty_config_load_string(ghostty_config_t, const char* str, uintptr_t len, const char* label);
```

It feeds the buffer to the public `Config.loadIter` through a `cli.args.LineIterator` over a
fixed `std.Io.Reader`. That's what `loadReader` does, minus `expandPaths` (private upstream),
so relative paths in the buffer are not expanded; Deepscape's generated config must use
absolute paths. `label` only names the source in diagnostics. See `ghostty-ext/README.md`
and `building-ghostty-framework.md` for how the overlay is built.

## How Deepscape uses it

`GhosttyConfigSync.sync()` renders both variants into memory on launch and on every
settings change, and posts `GhosttyConfigSync.didChange` when the text or the base variant
changed. `TerminalApp` observes that notification and rebuilds its configs through
`makeConfig(variant:)`, which calls `ghostty_config_load_string` with a label naming the
variant (shown in Ghostty's diagnostics).
