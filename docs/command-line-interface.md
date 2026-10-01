---
website-description: Control Deepscape and query its state from the terminal with the ds command.
---

# Command Line Interface

Deepscape ships with a `ds` command-line tool for controlling the app and querying system state from the terminal.

The CLI is installed automatically — on each launch, Deepscape creates a symlink at `~/.local/bin/ds` pointing to the binary inside the app bundle. Make sure `~/.local/bin` is in your `PATH`:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

Run `ds help` to see all available commands and `ds help <command>` for detailed usage.

Each Deepscape build ships its own `ds`, and a `ds` always talks to the build it came from — so
a debug build and a stable copy running side by side each answer their own `ds` commands. In
Deepscape's own terminals, `ds` is that build's copy: its directory comes first on `PATH` (see
[Shell Integration](terminal-emulator-windows.md#shell-integration)). Elsewhere, the
`~/.local/bin/ds` symlink points at whichever build launched last.

## Opening web links

`ds <url>` opens an http(s) link as a new browser tab in the front Deepscape window:

```sh
ds https://example.com
```

Deepscape's terminals set `BROWSER` to their build's `ds`, so command-line tools that open web
pages through `BROWSER` — `gh`, `git web--browse`, Python's `webbrowser`, and others — open them
as Deepscape tabs instead of in your default browser. A `BROWSER` you set yourself (in your shell
startup, or in the environment Deepscape was launched with) takes precedence.

