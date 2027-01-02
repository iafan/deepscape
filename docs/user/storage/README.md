# Stored Session and Settings

Deepscape keeps everything it stores in plain files you can read, back up and edit — almost all
of it in one folder, `~/.deepscape/`. Knowing where things are helps when you move to a new Mac,
keep your setup in a dotfiles repository, or look into a problem.

## In this section

- [Configuration file](configuration-file.md) — `settings.json`, and editing it by hand.
- [Session file](session-file.md) — `session.json`: what’s restored, and when it’s written.
- [Browser history and permissions](history-and-permissions.md) — `data.db3`, website data and
  per-site permissions.
- [Session log](session-log.md) — `session.log`, for diagnosing problems.

## Where everything is

| Path | What it holds |
|---|---|
| `~/.deepscape/settings.json` | Your settings (see [Configuration file](configuration-file.md)) |
| `~/.deepscape/themes/` | Your themes and typography presets (see [Theme support](../look/themes.md#theme-files)) |
| `~/.deepscape/session.json` | The open windows, restored at the next launch (see [Session file](session-file.md)) |
| `~/.deepscape/data.db3` | Address bar history and per-site decisions (see [Browser history and permissions](history-and-permissions.md)) |
| `~/.deepscape/session.log` | A log of what the app did since it launched (see [Session log](session-log.md)) |
| `~/.deepscape/ds.sock` | The control socket, there only while its setting is on (see [Letting programs control Deepscape](../automation/control-socket.md)) |
| `~/.deepscape/keyboard.json` | Your leader keymap, if you’ve replaced the built-in one |
| `~/.deepscape/adblock-rules/` | Filter lists for ad blocking |
| `~/.deepscape/apps/` | Installed plugin apps |
| `~/.deepscape/layouts/` | Your reusable layouts (see [Reusable layouts](../layouts/reusable-layouts.md)) |
| `~/.deepscape/live-wallpapers/` | Live wallpaper packs |
| `<project>/.deepscape/*.json` | A project’s workspace configs, opened with `ds open` |
| `<project>/.deepscape/apps/` | Plugin apps for that project only |

Outside that folder, macOS keeps the browser’s own data — cookies, site storage and cache — in
`~/Library/WebKit/com.ittylab.Deepscape/`, and Deepscape keeps compiled ad-blocking rules and the
last downloaded update in `~/Library/Caches/`.

## Two copies side by side

A development build of Deepscape shares `~/.deepscape/` with a regular copy but keeps its own
settings, session, database, log and control socket, named with a `-debug` suffix
(`settings-debug.json`, `session-debug.json`, `data-debug.db3`, `session-debug.log`,
`ds-debug.sock`). The keymap, filter lists, apps and wallpaper packs are shared.

Next: [Configuration File](configuration-file.md)
