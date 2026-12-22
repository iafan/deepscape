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
- `ghostty_deepscape_experimental` — the experimental patches compiled in (`osc8-hover`),
  logged at launch so a session log names the build that produced it.
- `ghostty_deepscape_set_osc8_hover` — **experimental**: while a program captures the mouse,
  underline an OSC 8 hyperlink under the pointer and report it through `MOUSE_OVER_LINK` on a
  plain hover, which upstream does only with Shift and Cmd/Ctrl held. Clicks still go to the
  program. Set from the `terminal.hoverLinksInPrograms` setting (`GhosttyConfigSync.sync`).
  Backed by `src/osc8_hover.zig` and `patches/0003-experimental-osc8-hover.patch`, which adds
  the hover-only OSC 8 lookup to `Surface.zig`, redraws the screen when the pointer leaves a
  link (upstream leans on a modifier release for that), and lifts the renderer's modifier
  check for it.

- `ghostty_deepscape_surface_set_hold_cursor` — draw an unfocused surface's cursor in its focused
  shape, steady, instead of the hollow block. A terminal hidden by a tab switch is unfocused but
  keeps its last frame on its layer, and that frame is the first thing shown when the tab returns;
  holding the cursor keeps the outline from flashing before focus lands
  (`TerminalContainer.viewWillMove`). Appearance only: programs still get their focus reports.
  Backed by `patches/0007-hold-cursor.patch`, which adds the flag to the renderer.

- `ghostty_deepscape_viewport_links` / `ghostty_deepscape_viewport_links_free` — every link
  visible in a surface's viewport, for Deepscape's keyboard hint navigation: OSC 8 hyperlinks
  (runs of cells sharing a URI, joined across soft wraps) and matches of the configured `link`
  regexes over the viewport text, each with its start/end cells, plus the grid geometry in
  points to place them. Modifiers and mouse capture are ignored. Backed by
  `src/viewport_links.zig`; no patch — it reads the screen, `DerivedConfig.links` and the
  surface size directly.

- `ghostty_deepscape_set_program_status_cb` — every program status report (OSC 7501) from every
  surface, unfiltered: each state, including `clear`, with id, kind, progress, app and decoded
  title/message. While the callback is set, the terminal also answers a program's support query
  (`OSC 7501 ; ?`), and a full reset (RIS) reports a `clear` without an id, as libghostty-vt does.
  The callback runs on the surface's IO thread with the terminal locked. libghostty-vt has this
  protocol, but the termio stream handler behind `ghostty.h` drops it; `src/program_status.zig` and
  `patches/0005-program-status.patch` route it to the callback. Drop both once upstream adds an
  embedded action for it. Deepscape notifies on blocked/done/error
  (`TerminalContainer+ProgramStatus.swift`).

## Behavior patches

Patches that change upstream behavior without adding an export:

- `patches/0004-bin-dir-first.patch` — puts the app's binary directory (`GHOSTTY_BIN_DIR`, the
  app's `Contents/MacOS`) **first** on a terminal's `PATH`, where upstream appends it last, so
  `ds` in a Deepscape terminal is that build's own copy rather than `~/.local/bin/ds`, which
  points at whichever build launched last. `src/termio/Exec.zig` prepends it when starting the
  shell; the bash, zsh, fish and elvish integration scripts move it back to the front once the
  shell's startup files have run (nushell's has no `path` feature). The scripts ship from
  `resources/ghostty/shell-integration/`, which `build-ghostty.mjs` refreshes from the patched
  build.
- `patches/0006-cursor-blink-refocus.patch` — restarts the cursor blink timer when its
  cancellation completes on a surface that is focused again. Losing focus cancels the timer
  asynchronously, and gaining focus before that cancel lands sees the timer as still running and
  leaves it alone, so the cursor stops blinking until the next focus change. Deepscape sends that
  sequence for every new terminal: `createSurface` unfocuses a surface that isn't first responder
  yet, and `becomeFirstResponder` refocuses it straight after. Drop the patch once upstream fixes
  the race in `src/renderer/Thread.zig`.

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
- `src/renderer/generic.zig` — patched to underline a hovered OSC 8 link without modifiers
  (`0003-experimental-osc8-hover.patch`) and to hold the focused cursor (`0007-hold-cursor.patch`)
- `src/renderer/Thread.zig` — patched in `cursorTimerCallback` (`0006-cursor-blink-refocus.patch`)
- `src/apprt/embedded.zig` — `Surface.core_surface`, `Surface.getContentScale`
- `src/Surface.zig` — `renderer_state`, `size`, `renderer`, `refreshCallback`,
  `config.links`/`link_osc8`; patched in `cursorPosCallback` and `mouseRefreshLinks`, beside
  `linkAtPos` (`0003-experimental-osc8-hover.patch`)
- `src/terminal/PageList.zig` — viewport `pin`, `getTopLeft`/`getBottomRight`, `pointFromPin`,
  `Pin.cells`, `Pin.rowAndCell` (`viewport_links.zig`)
- `src/terminal/page.zig` — `Row.wrap`/`Row.hyperlink`, `Cell.hyperlink`/`Cell.wide`,
  `Page.lookupHyperlink`, `hyperlink_set` (`viewport_links.zig`)
- `src/terminal/Screen.zig` — `selectionStringMap` (`viewport_links.zig`)
- `src/terminal/StringMap.zig` — `searchIterator`, `Match.offset`/`region`/`selection`
  (`viewport_links.zig`)
- `src/termio/stream_handler.zig` — patched to hand `.program_status` to
  `deepscape/program_status.zig` and report a `clear` on full reset (`0005-program-status.patch`);
  `surface_mailbox`, `termio_mailbox`, `renderer_state`, `termio_messaged`
- `src/terminal/osc/parsers/program_status.zig` — `Report.readOption`/`writeText`, the
  `max_title_bytes`/`max_msg_bytes` limits
- `src/termio/Exec.zig` — patched to prepend `GHOSTTY_BIN_DIR` to `PATH` (`0004-bin-dir-first.patch`)
- `src/shell-integration/bash/ghostty.bash` — patched `path` feature (`0004-…`)
- `src/shell-integration/zsh/ghostty-integration` — patched `path` feature (`0004-…`)
- `src/shell-integration/fish/vendor_conf.d/ghostty-shell-integration.fish` — patched `path` feature (`0004-…`)
- `src/shell-integration/elvish/lib/ghostty-integration.elv` — patched `path` feature (`0004-…`)
