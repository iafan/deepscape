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
