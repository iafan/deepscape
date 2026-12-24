# Pinned Tabs with Pre-configured Commands

A terminal tab can be given a **command** to run instead of an interactive shell — a dev server,
a log tail, a test watcher, an agent. Such a tab is pinned to its job: it knows what it runs and
where, and it’s protected from being closed by accident.

## Setting one up

Double-click the tab, or right-click it and choose **Edit…**:

- **Command** — what to run. It runs through your login shell, exactly as if you had typed it at
  the prompt, so everything on your usual `PATH` and your shell’s aliases are available. Clear it
  to turn the tab back into an interactive shell.
- **Initial working directory** — where new sessions start. **Use current directory** fills in
  the folder the shell is in now. Left empty, the tab starts in its project’s folder.
- **Auto-run on open** — whether the command starts as soon as the tab opens.
- **Title** — a fixed label for the tab; leave it empty for the default.

Terminal tabs with commands can also come from a layout file or project configuration (the
`command`, `autorun` and `initialDir` fields — see [Session / layout config file format](../technical/config-file-format.md)).

## Running on demand

With **Auto-run on open** off (the default), the command doesn’t start on its own. The tab shows a
card with the command and an **Enter** badge; click it, double-click anywhere on the pane, or press
**Enter** while the pane is focused to run it. When the command exits, the card comes back so you
can run it again.

With **Auto-run on open** on, the command starts as soon as the tab opens, and starts again
whenever it exits.

## How a pinned terminal behaves

- **No close button.** A terminal with a command (or a title you gave it) shows no ✕ on hover, so
  a stray click can’t stop your server. **Close Tab** on its menu still closes it.
- **It remembers where it was.** A restored terminal reopens in the folder its shell was last in —
  unless it has an initial working directory, which always wins.
- **Edits apply to the next start.** Changing the command, directory or auto-run of a running
  terminal leaves whatever it runs alone — if you started `claude` by hand in a shell, you can
  give the tab the command `claude` without stopping it. The new settings take over when the
  tab’s shell or command exits, or when you choose **Reload**. A tab waiting at its run card
  picks them up right away.
- **Scrollback isn’t restored.** After a relaunch the terminal starts a fresh session; only its
  folder, command and settings come back.

Next: [Terminal Configuration Options](configuration.md)
