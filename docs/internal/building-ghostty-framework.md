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

## Build

From the project root:

```sh
git clone --depth 1 https://github.com/ghostty-org/ghostty.git
cd ghostty
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  zig build -Doptimize=ReleaseFast \
            -Demit-xcframework=true \
            -Demit-macos-app=false \
            -Dxcframework-target=native
```

This produces `macos/GhosttyKit.xcframework/` (~135 MB).

`DEVELOPER_DIR` is required because the default `xcode-select -p` often points to `/Library/Developer/CommandLineTools`, which doesn't include the full SDK. The build will fail with `DarwinSdkNotFound` without it.

## Install

From the project root (after building):

```sh
mkdir -p Deepscape/Frameworks
cp -R ghostty/macos/GhosttyKit.xcframework Deepscape/Frameworks/
```

Both `ghostty/` and `Deepscape/Frameworks/` are in `.gitignore`.

## Shell-integration resources

libghostty injects shell-integration scripts into each terminal's shell to enable OSC 7
working-directory reporting (which powers terminal **working-directory persistence** in
saved sessions), title reporting, cursor-shape integration, etc. It finds those scripts
via the `GHOSTTY_RESOURCES_DIR` environment variable, which `TerminalApp` sets at startup
to the bundled `resources/ghostty` directory. Without the scripts present, libghostty logs
`no resources dir set, shell integration disabled` and none of the above works.

Unlike the framework binary, these scripts **are** checked into git (they're small, ~72K)
at `resources/ghostty/shell-integration/`. The `zig build` above emits them at
`ghostty/zig-out/share/ghostty/shell-integration/`. Copy them into the bundled resources:

```sh
rm -rf resources/ghostty/shell-integration
cp -R ghostty/zig-out/share/ghostty/shell-integration resources/ghostty/
```

Use `cp -R` so the hidden `zsh/.zshenv` is preserved — Ghostty points `ZDOTDIR` at the
bundled `shell-integration/zsh` directory, and zsh integration silently fails without it.

The `resources/` folder is a synchronized Xcode group, so the files are bundled into
`Deepscape.app/Contents/Resources/resources/ghostty/…` automatically on the next build —
no `project.pbxproj` edit needed. (We don't bundle Ghostty's `themes/` or `terminfo/`;
terminal colors come from the generated `~/.deepscape/ghostty-light.conf` /
`ghostty-dark.conf`.)

## Fresh clone

After cloning Deepscape on a new machine, there is no `ghostty/` directory or framework binary. Follow the full **Prerequisites**, **Build**, and **Install** sections above before building Deepscape.

## Update

To update an existing `ghostty/` checkout to a newer version, from the project root:

```sh
cd ghostty
git pull
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  zig build -Doptimize=ReleaseFast \
            -Demit-xcframework=true \
            -Demit-macos-app=false \
            -Dxcframework-target=native
cd ..
cp -R ghostty/macos/GhosttyKit.xcframework Deepscape/Frameworks/
rm -rf resources/ghostty/shell-integration
cp -R ghostty/zig-out/share/ghostty/shell-integration resources/ghostty/
```

Always refresh `resources/ghostty/shell-integration/` together with the framework so the injected scripts match the embedded libghostty version (see **Shell-integration resources**).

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
| `-Demit-xcframework=true` | Build the xcframework |
| `-Demit-macos-app=false` | Skip building the Ghostty.app bundle (which would need `xcode-select` pointed at Xcode) |
| `-Dxcframework-target=native` | Build for macOS only (skip iOS/simulator cross-compilation) |

## Linked system frameworks

The Xcode project links these alongside `libghostty-internal.a`:

- Metal, QuartzCore, CoreText, Security, Carbon
- libc++, libz
