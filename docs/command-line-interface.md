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
ds [config-path]
```

### Open a window using auto-discovered config

```sh
cd ~/my-project
ds
```

This looks for `.deepscape/config.json` in the current directory. If found, the window opens with that configuration. If not found, a default empty window opens.

### Open a window with an explicit config file

```sh
ds /path/to/config.json
ds ./configs/dashboard.json
```

Both absolute and relative paths work. Relative paths are resolved against the current directory.

## Behavior

- **App not running:** `ds` launches Deepscape and applies the config to the initial window.
- **App already running:** `ds` opens a new window with the config. Existing windows are not affected.
- **No config found:** A default empty window opens (or the app activates with a blank window on cold launch).
