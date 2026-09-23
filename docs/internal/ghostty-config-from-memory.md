# Loading Ghostty config from memory

**Status:** `ghostty_config_load_string` is available through Deepscape's libghostty overlay
(`ghostty-ext/`); Deepscape doesn't call it yet. Upstream declined the API in
[ghostty-org/ghostty#14360](https://github.com/ghostty-org/ghostty/discussions/14360): they
add new C APIs only when the Ghostty macOS app needs them, and suggest embedders maintain
their own libghostty extensions.

## Problem

libghostty's C API loads config only from files on disk. Deepscape generates its terminal
config itself: `GhosttyConfigSync` renders `resources/settings/ghostty.conf.template` into
`ghostty-light.conf` / `ghostty-dark.conf` under `~/.deepscape`. `TerminalApp` then loads
those files back with `ghostty_config_load_file` (for the base config, on reload, and for
the per-tab theme configs). The files exist only to cross that API boundary.

## What libghostty offers today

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

## What adopting it would change in Deepscape

`GhosttyConfigSync` would return the rendered text instead of writing files, and
`TerminalApp` would pass it to `ghostty_config_load_string`, with the per-build
file name as the diagnostics `label`. Whatever currently watches `GhosttyConfigSync.managedPaths`
for changes would have to be driven by settings changes instead.
