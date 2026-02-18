# Command Line Interface

Deepscape ships with a `ds` command-line tool for controlling the app from the terminal.

## Installation

The `ds` binary is embedded inside the Deepscape app bundle at:

```
Deepscape.app/Contents/MacOS/ds
```

On launch, Deepscape checks for a symlink at `~/.local/bin/ds`. If the symlink is missing or points to the wrong location, Deepscape creates or updates it. This means the symlink stays correct even if you move the app.

Make sure `~/.local/bin` is in your `PATH`. Add this to your shell profile (`.zshrc`, `.bashrc`, etc.) if it isn't already:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

## Commands

Running `ds` with no arguments displays usage information and a list of available commands.

### open

```sh
ds open                          # Open all configs in .deepscape/
ds open app                      # Open .deepscape/app.json by name
ds open /path/to/config.json     # Open a specific config file
ds open ./configs/dashboard.json # Relative paths work too
```

Open workspace windows from the current directory's `.deepscape/` folder.

When called without arguments, opens all `*.json` files in `.deepscape/`. When called with a name (e.g. `app`), opens `.deepscape/app.json`. When called with a path ending in `.json`, opens that specific config file. Both absolute and relative paths are supported.

- **App not running:** `ds open` launches Deepscape and opens a window for each config.
- **App already running, same config:** The existing window is updated with the latest config and brought to front.
- **App already running, new config:** A new window is created.
- **No config found:** A default blank window opens.
- **File watching:** After `ds open` runs, config files are watched for changes. Edits update windows automatically. Adding or removing `.json` files in `.deepscape/` creates or closes windows accordingly.

### close

```sh
ds close                          # Close all windows from .deepscape/
ds close app                      # Close the .deepscape/app.json window
ds close /path/to/config.json     # Close a specific config's window
ds close ./configs/dashboard.json # Relative paths work too
```

Close workspace windows managed by configs in the current directory and stop the associated file watchers. Accepts the same arguments as `open` — no arguments closes all config windows, a name closes that specific window, and a `.json` path closes the window for that config file. This is the symmetrical inverse of `ds open`: after `ds close`, the app state matches what it was before the corresponding `ds open`.

### quit

```sh
ds quit
ds exit   # alias
```

Signals the Deepscape app to quit.

### help

```sh
ds help          # List all commands
ds help open     # Show detailed help for a command
```

Show help information. When called without arguments, lists all available commands with short descriptions. When called with a command name, shows the detailed description for that command.
