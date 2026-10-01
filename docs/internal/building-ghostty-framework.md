# Building GhosttyKit.xcframework

Deepscape embeds [Ghostty](https://ghostty.org) as a static library for native terminal tabs. The framework binary is not checked into git — you need to build it locally.

## Prerequisites

```sh
brew install zig gettext
```

Zig 0.16.0+ is required (matches Ghostty's `minimum_zig_version`). Xcode must be installed — the build needs the full macOS SDK, not just Command Line Tools.

The build also compiles Metal shaders, which needs the Metal Toolchain component (not bundled with Xcode by default). Install it once with:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -downloadComponent MetalToolchain
```

Without it the build fails with `cannot execute tool 'metal' due to missing Metal Toolchain`.

## Build and install

From the project root, clone Ghostty once:

```sh
git clone https://github.com/ghostty-org/ghostty.git
```

Then build and install with:

```sh
node scripts/build-ghostty.mjs
```

The script:

1. applies Deepscape's overlay (`ghostty-ext/`, see **Deepscape's C API overlay** below);
2. runs, in `ghostty/`:
   ```sh
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
     zig build -Doptimize=ReleaseFast -Dstrip=false -Demit-xcframework=true \
               -Demit-macos-app=false -Dxcframework-target=native
   ```
   which produces `ghostty/macos/GhosttyKit.xcframework/` (~165 MB);
3. restores `ghostty/` to its pristine upstream state;
4. copies the framework to `Deepscape/Frameworks/`, adds the overlay header to its module
   map, and checks that the overlay's symbols were exported;
5. refreshes `resources/ghostty/shell-integration/` (see **Shell-integration resources**);
6. records the built commit as the local ref `refs/deepscape/built` in `ghostty/` (see
   **Update**).

`DEVELOPER_DIR` is required because the default `xcode-select -p` often points to `/Library/Developer/CommandLineTools`, which doesn't include the full SDK. The build will fail with `DarwinSdkNotFound` without it.

Both `ghostty/` and `Deepscape/Frameworks/` are in `.gitignore`.

## Deepscape's C API overlay

Upstream only adds C APIs the Ghostty macOS app needs, so Deepscape keeps its own in
`ghostty-ext/`: Zig `export fn`s, a `ghostty_deepscape.h` header, and a minimal set of
patches to upstream files (one line in `src/main_c.zig` that imports the overlay, plus the
**experimental** renderer-health instrumentation in `src/renderer/` — see
`docs/internal/libghostty-deadlock-issue.md`). `build-ghostty.mjs` applies it only for the duration of the build, so `ghostty/`
never carries local changes and `git pull` never conflicts. Swift sees the extra functions
through the usual `import GhosttyKit`. See `ghostty-ext/README.md` for the exports,
how to add one, and the upstream files the overlay depends on.

## Shell-integration resources

libghostty injects shell-integration scripts into each terminal's shell to enable OSC 7
working-directory reporting (which powers terminal **working-directory persistence** in
saved sessions), title reporting, cursor-shape integration, etc. It finds those scripts
via the `GHOSTTY_RESOURCES_DIR` environment variable, which `TerminalApp` sets at startup
to the bundled `resources/ghostty` directory. Without the scripts present, libghostty logs
`no resources dir set, shell integration disabled` and none of the above works.

Unlike the framework binary, these scripts **are** checked into git (they're small, ~72K)
at `resources/ghostty/shell-integration/`. The `zig build` emits them at
`ghostty/zig-out/share/ghostty/shell-integration/`, and `build-ghostty.mjs` copies them into
the bundled resources. The copy keeps the hidden `zsh/.zshenv` — Ghostty points `ZDOTDIR` at
the bundled `shell-integration/zsh` directory, and zsh integration silently fails without it.
The scripts come from the patched build, so they carry the overlay's changes to them
(`ghostty-ext/patches/0004-bin-dir-first.patch`, which keeps the app's `ds` first on `PATH`)
and differ from upstream's.

The `resources/` folder is a synchronized Xcode group, so the files are bundled into
`Deepscape.app/Contents/Resources/resources/ghostty/…` automatically on the next build —
no `project.pbxproj` edit needed. Ghostty's `themes/` aren't bundled — terminal colors come
from Deepscape's settings via `GhosttyConfigSync`.

The compiled terminfo entries for `xterm-ghostty` / `ghostty` are bundled too, at
`resources/ghostty/terminfo/` (checked in; `build-ghostty.mjs` doesn't refresh them).
libghostty sets `TERM=xterm-ghostty`, and `TabViewStore.terminalEnvVars` points
`TERMINFO_DIRS` there so programs in the terminal can resolve it — without it, key and
cursor handling (e.g. backspace) breaks.

Shell integration's `ssh-terminfo` / `ssh-env` features stay off (`GhosttyConfigSync`): they
wrap `ssh` in `"$GHOSTTY_BIN_DIR/ghostty" +ssh`, Ghostty's own CLI, which Deepscape doesn't
ship — `GHOSTTY_BIN_DIR` is the app's `Contents/MacOS` — so every `ssh` would fail.

## Fresh clone

After cloning Deepscape on a new machine, there is no `ghostty/` directory or framework binary. Follow the **Prerequisites** and **Build and install** sections above before building Deepscape.

## Update

To update `ghostty/` to upstream `main` and rebuild, from the project root:

```sh
node scripts/build-ghostty.mjs --pull
```

If a patch in `ghostty-ext/patches/` no longer applies, the script stops with the patch's
name and leaves `ghostty/` clean. Regenerate the patch (see `ghostty-ext/README.md`) and
rerun. `node scripts/check-ghostty.mjs` (the check-libghostty skill) reports this ahead of
time, along with whether the upstream changes since the built commit warrant a rebuild at all.
It remembers the last commit it reviewed in the local ref `refs/deepscape/checked`, so each
run lists only newer commits. `build-ghostty.mjs` records the commit it installed as
`refs/deepscape/built`, which the check uses as the rebuild baseline. `--since <rev>`
summarizes everything from `<rev>` instead, without moving the checked ref; `<rev>` can be a
name under `refs/deepscape/` (`--since built`) or any git revision.

Then rebuild Deepscape. If the Ghostty C API changed, update `TerminalApp.swift` and `TerminalView.swift` to match.

Commit message format:

```
Upgrade libghostty to {short-sha}

{additional info}
```

## Build flags

| Flag | Purpose |
|------|---------|
| `-Doptimize=ReleaseFast` | Optimized build (use `Debug` for development) |
| `-Dstrip=false` | Keep DWARF in the static library (ReleaseFast strips by default), so the release dSYM resolves Ghostty's frames in hang reports. The shipped app is stripped either way |
| `-Demit-xcframework=true` | Build the xcframework |
| `-Demit-macos-app=false` | Skip building the Ghostty.app bundle (which would need `xcode-select` pointed at Xcode) |
| `-Dxcframework-target=native` | Build for macOS only (skip iOS/simulator cross-compilation) |

## Linked system frameworks

The Xcode project links these alongside `libghostty-internal.a`:

- Metal, QuartzCore, CoreText, Security, Carbon
- libc++, libz
