# Debug vs Release builds

A local debug build (`Deepscape-Debug.app`, produced by the `Deepscape` scheme in the
Debug configuration) is meant to run **side by side** with an installed stable copy on the
same machine. To make that safe, the two builds are set apart in three ways: the product
bundle, the app icon, and the handful of support files a debug run must keep to itself.
Everything else — the `~/.deepscape` home directory and most of its contents — is
deliberately shared, so debugging exercises live data rather than a parallel profile.

## App bundle

| | Debug | Release |
|---|---|---|
| Product name | `Deepscape-Debug.app` | `Deepscape.app` |
| `ASSETCATALOG_COMPILER_APPICON_NAME` | `AppIconDebug` | `AppIcon` |
| Bundle identifier | `com.ittylab.Deepscape.debug` | `com.ittylab.Deepscape` |

The distinct product name lets both apps sit in `/Applications` (or a build folder)
without colliding. The bundle identifier **must also differ**: TCC keys privacy grants
(Documents / "Files & Folders", camera, mic, notifications) on bundle id + code-signing
requirement, so two coexisting bundles sharing one id thrash each other's TCC record — the
Developer ID–signed stable copy and the Apple Development–signed debug build each
invalidate the other's grant, and neither ever persists (you get re-prompted on every
launch). A distinct debug id lets each build hold its own grants. This does **not** affect
the shared profile: `~/.deepscape` resolves from `$HOME` (`AppEnvironment.supportDir`),
independent of bundle id, so the debug build still reads the same live data — the per-build
suffix files above are the only separation there.

## Icon

The debug build compiles a separate app icon (`AppIconDebug.icon`) so its Dock tile is
visually distinct from a stable copy running beside it — you can tell at a glance which
window belongs to which build. Release uses `AppIcon.icon`. This is the only cosmetic
difference; the UI is otherwise identical.

## Per-build support files

Both builds share `~/.deepscape`, so any file a debug run *writes* would otherwise clobber
the stable copy's version. The files a debug run must not share are routed through
`AppEnvironment.perBuildSupportFile(_:)`, which appends a `-debug` suffix before the
extension for a debug build and leaves the name untouched for release:

| Purpose | Release | Debug |
|---|---|---|
| Window session / layout | `session.json` | `session-debug.json` |
| Settings | `settings.json` | `settings-debug.json` |
| Debug log | `session.log` | `session-debug.log` |
| SQLite database (URL history) | `data.db3` | `data-debug.db3` |
| Terminal config (light) | `ghostty-light.conf` | `ghostty-light-debug.conf` |
| Terminal config (dark) | `ghostty-dark.conf` | `ghostty-dark-debug.conf` |

The single knob is `AppEnvironment.isDebugBuild` (a `#if DEBUG` flag). All of the above
derive from `perBuildSupportFile`, so a debug run keeps its own window layout, preference
tweaks, debug trace, browsing history, and terminal appearance without disturbing the
stable copy — and vice versa.

## Shared files

Anything resolved through `AppEnvironment.supportFile(_:)` (no suffix) is shared between
both builds — e.g. `keyboard.json` and the plugin app registry. Add a file to
`perBuildSupportFile` only when a debug run writing it would corrupt or overwrite state a
stable copy relies on; otherwise prefer sharing, so testing sees real data.

`AppEnvironment.swift` is the single source of truth for all of this — the file list above
is derived from its `perBuildSupportFile` accessors.
