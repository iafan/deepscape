# Command Line Interface

Deepscape ships with a `ds` command-line tool for opening windows from the terminal.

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

## Usage

```
ds [name | config-path]
```

### Open all configs in the current directory

```sh
cd ~/my-project
ds
```

This enumerates every `*.json` file in `.deepscape/` and opens a window for each one. If `.deepscape/` doesn't exist or is empty, a default blank window opens.

### Open a single config by name

```sh
ds app
```

This opens `.deepscape/app.json` in the current directory. Only that window is affected — other windows are left alone.

### Open a specific config file

```sh
ds /path/to/config.json
ds ./configs/dashboard.json
```

Both absolute and relative paths work. Relative paths are resolved against the current directory.

## Behavior

- **App not running:** `ds` launches Deepscape and opens a window for each config.
- **App already running, same config:** The existing window is updated with the latest config and brought to front.
- **App already running, new config:** A new window is created.
- **No config found:** A default blank window opens (or the app activates with a blank window on cold launch).
- **File watching:** After `ds` runs, config files are watched for changes. Edits update windows automatically. Adding or removing `.json` files in `.deepscape/` creates or closes windows accordingly.
