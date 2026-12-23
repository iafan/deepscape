# The `ds` CLI Tool

Deepscape ships with a `ds` command for controlling the app from a terminal — in Deepscape or in
any other terminal app. Its main job is opening a project’s workspace: a set of windows described
in JSON files in the project’s `.deepscape/` folder. It also opens links as tabs and lists displays
and desktops.

For example, with `my-project/.deepscape/app.json` describing a browser and a terminal side by
side, running

```sh
cd my-project
ds open
```

opens that window. [Session / layout config file format](../technical/config-file-format.md)
describes what such a file contains.

## Installation

`ds` is installed automatically: each time Deepscape launches, it points the symlink
`~/.local/bin/ds` at the `ds` inside its own app bundle. Make sure `~/.local/bin` is on your
`PATH` — for zsh, add this to `~/.zshrc`:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

## Commands

| Command | What it does |
|---|---|
| `ds open` | Open the windows of every config in `.deepscape/` in the current folder |
| `ds open <name>` | Open `.deepscape/<name>.json` |
| `ds open <path>.json` | Open that config file (absolute or relative path) |
| `ds open <path>` | Open any other file, such as a PDF, as a new tab in the front window |
| `ds close [name \| path.json]` | Close the open windows a config describes (matched by their `id`) |
| `ds <url>`, `ds open <url>` | Open an http(s) or `file://` link as a new tab in the front window; a `file://` link to a missing file reports an error |
| `ds list displays` | List connected displays with their UUIDs, resolution and position |
| `ds list desktops` | List desktops (Spaces) by display, with their UUIDs |
| `ds quit` | Quit Deepscape (alias: `ds exit`) |
| `ds help [command]` | List commands, or show one command’s details |

`ds` with no arguments prints the list of commands. `ls` is an alias for `list`.

A bare word after `ds open` names a config when `.deepscape/<name>.json` exists, and a file in the
current folder otherwise. When `ds open` or `ds close` can’t find the config or file you named, it
says so and exits with an error.

Configs aren’t watched: after editing one, run `ds open` again. A window whose `id` matches an
open window updates that window in place; any other window opens as a new one. Windows not in the
config are left alone. See [Session / layout config file format](../technical/config-file-format.md) for what a config holds.

The UUIDs from `ds list displays` and `ds list desktops` are the ones a config’s `placements` use to
put a window on a particular display or desktop.

## Which Deepscape it talks to

Each Deepscape copy ships its own `ds`, and a `ds` always talks to the copy it came from. That
matters when two copies run side by side — a stable one and a newer build, for example:

- **Inside Deepscape’s terminals**, `ds` is always the running copy’s own. Shell integration puts
  that copy’s app bundle folder first on `PATH`, ahead of `~/.local/bin` and anything your startup
  files add, so `ds open` in a terminal always reaches the app the terminal belongs to.
- **Elsewhere** — Terminal.app, scripts, other apps — `ds` is whatever `~/.local/bin/ds` points
  at, which is the copy that launched most recently.

The same copy-specific `ds` is what Deepscape’s terminals put in the `BROWSER` environment
variable, so a command-line tool that opens a web page opens it as a tab in the Deepscape you’re
working in. A `BROWSER` you set yourself takes precedence.

Next: [Letting Programs Control Deepscape](control-socket.md)
