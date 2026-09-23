# Loading Ghostty config from memory

**Status:** proposed upstream, not implemented. Upstream discussion:
[ghostty-org/ghostty#14360](https://github.com/ghostty-org/ghostty/discussions/14360).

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

## Proposed API

```c
void ghostty_config_load_string(ghostty_config_t, const char* str, uintptr_t len, const char* path);
```

Implementation sketch for `CApi.zig` (plus making `loadReader` `pub` and declaring the
function in `ghostty.h`):

```zig
export fn ghostty_config_load_string(self: *Config, ptr: [*]const u8, len: usize, path: [*:0]const u8) void {
    var reader: std.Io.Reader = .fixed(ptr[0..len]);
    self.loadReader(global.alloc(), &reader, std.mem.span(path)) catch |err| {
        log.err("error loading config from string err={}", .{err});
    };
}
```

## Options

- **Wait for upstream.** If #14360 is accepted, adopt the API once it lands and the
  framework is rebuilt (see `building-ghostty-framework.md`).
- **Carry a local patch.** Small, but every libghostty update would have to re-apply it
  (the `check-libghostty` flow would need to know about it).
- **Keep the files.** They are derived from Deepscape's own settings and cheap to write,
  so there is no pressing need.

## What adopting it would change in Deepscape

`GhosttyConfigSync` would return the rendered text instead of writing files, and
`TerminalApp` would pass it to `ghostty_config_load_string`. The `path` would be virtual,
e.g. the current per-build path. Whatever currently watches `GhosttyConfigSync.managedPaths`
for changes would have to be driven by settings changes instead.
