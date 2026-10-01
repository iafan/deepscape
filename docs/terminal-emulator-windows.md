---
website-description: Embedded terminals powered by Ghostty's libghostty, and how to configure them.
---

# Terminal Windows

## Embedded Terminal

Deepscape includes a native terminal powered by [Ghostty](https://ghostty.org)'s libghostty. Set a tab's `app` field to `"terminal"` to embed a terminal. By default a new terminal starts in the project directory — both for the default shell and for custom commands; set `initialDir` to start somewhere else (see [Initial Working Directory](#initial-working-directory)).

### Basic Usage

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "Shell", "kind": "terminal" }
                ]
            }
        }
    ]
}
```

To run a specific command instead of the default shell, use the `command` field:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "Server", "kind": "terminal", "command": "npm run dev" }
                ]
            }
        }
    ]
}
```

A `command` runs through your **login + interactive shell** (`$SHELL -l -i -c`), so it
resolves exactly as if you had typed it at the prompt — `~/.zprofile` / `~/.zshrc` (and
their PATH additions, version managers, and shims) are sourced first. This means tools on
your interactive `PATH` (e.g. `claude`, `nvm`-managed `node`) work without an absolute path.

### Deferring a Command (Click to Run)

By default a `command` runs immediately when the terminal opens. To instead present the
command and let the user start it with a click, leave `autorun` off (the default). The
terminal shows a centered card with the command and an **Enter** hint; clicking the card —
or pressing Enter while the pane is focused — starts the command. When the command exits,
the card reappears so it can be re-run.

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "Server", "kind": "terminal", "command": "npm run dev", "autorun": false }
                ]
            }
        }
    ]
}
```

Set `"autorun": true` to run the command right away instead. Without a `command`, an
interactive shell always opens and `autorun` has no effect.

You can also set the command and auto-run behavior from the UI: right-click a terminal
tab and choose **Edit…** to enter a **Command** and toggle **Auto-run on open**. Clearing
the command reverts the tab to an interactive shell.

### Initial Working Directory

By default a new terminal starts in the project directory. Set `initialDir`
to an absolute path to start somewhere else:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "Server", "kind": "terminal", "initialDir": "/Users/me/code/api", "command": "npm run dev" }
                ]
            }
        }
    ]
}
```

This is where the shell (or a `command`, including a manual command started from its
"click to run" card) begins. You can also set it from the **Edit…** dialog's **Initial
working directory** field (a leading `~` is expanded). It applies only to **new** sessions:
a restored terminal reopens in whatever directory the shell was last in (`currentDir`,
captured automatically on save), so editing it doesn't disturb a shell that's already
running. If the path no longer exists, the terminal falls back to the project directory.

### Opening Links

Hold **Cmd** and point at a URL in terminal output: the link is underlined, the pointer
turns into a hand, and its address shows in a small bar at the bottom-left corner (see
**Show link address on hover** in Settings). **Cmd-click** opens it in a new browser tab of
the window you clicked in.

Full-screen programs that capture the mouse (editors, pagers, TUI apps) receive mouse
movement and clicks themselves, so plain Cmd-hover doesn't highlight links there, and a
plain Cmd-click is handled by the program, which opens the link only if it supports that.
Hold **Cmd+Shift** to take the mouse back from the program: links are underlined with the
hand pointer, and Cmd+Shift-click opens them.

**Experimental:** with **Settings → Terminal → Highlight links in full-screen programs** on,
pointing at a hyperlink in such a program underlines it and shows its address without
holding any keys. Clicking still goes to the program, so the link opens only if the program
supports that.

Programs can also print hyperlinks whose visible text differs from their target. Web
links open directly, the same way. Any other target — an email address, a local
file, or a link meant for another app — shows its full address and asks for confirmation
first, the same way a browser tab does.

Command-line tools that open web pages themselves through the `BROWSER` environment variable
(`gh`, `git web--browse`, Python's `webbrowser`, …) open them as Deepscape tabs too — see
[Command Line Interface](command-line-interface.md#opening-web-links). A program that ignores
`BROWSER` opens links in your default browser.

### Clipboard Prompts

A terminal asks before two kinds of clipboard access, showing what's at stake:

- **Unsafe pastes.** Pasting text with line breaks (into a program that hasn't turned on
  bracketed paste) or control characters could run commands the moment it lands, so
  Deepscape shows the text — control characters spelled out, e.g. `^[` for Escape — and
  asks first. Turn this off with **Settings → Terminal → Confirm unsafe pastes**.
- **Programs reading the clipboard.** A program can ask the terminal for your clipboard
  contents through an escape sequence, including one running on a remote host over SSH.
  **Settings → Terminal → Programs reading the clipboard** chooses whether that asks
  each time (the default), is always allowed, or is always denied.

### Shell Integration

Terminals running **zsh, bash, fish, elvish or nushell** load a small integration script
into the shell automatically — nothing to add to your shell config. It lets the terminal
know what the shell is doing, which several features depend on:

- **Working directory** — a restored terminal reopens in the directory its shell was last
  in.
- **Cursor shape** — the bar at the prompt in **Settings → Terminal → Cursor shape → Auto**.
- **`ds`** — the Deepscape build's own `ds` stays first on `PATH`, even after your shell
  startup files reorder it (see [Command Line Interface](command-line-interface.md)).
- **Command-finished notifications** — see below.

A terminal running another shell, or a `command` that isn't a shell, works normally but
without these.

### SSH to Older Hosts

Deepscape's terminal identifies itself as `xterm-ghostty`, and `ssh` passes that on to the
remote host. Newer systems know it (macOS 15 and later, and recent Linux distributions), but on
an older host, programs may report an unknown terminal type, and `clear`, `vim`, `less` or
`tmux` may misbehave. There are two ways to fix a host:

- **Install the terminal's description on it, once.** From a Deepscape terminal, run:

  ```sh
  infocmp -x xterm-ghostty | ssh host -- tic -x -
  ```

  This copies the description into `~/.terminfo` on the remote host, and every later session
  there gets the terminal's full capabilities.
- **Fall back to a terminal type every host knows.** Add `SetEnv TERM=xterm-256color` to the
  host's entry in `~/.ssh/config`:

  ```
  Host old-server
      SetEnv TERM=xterm-256color
  ```

  Nothing is installed on the host; sessions there use the widely supported `xterm-256color`.

### Command-Finished Notifications

When a shell command runs for a while and then finishes, Deepscape sends a notification
saying whether it succeeded, how long it took, and the directory it ran in — so you can
switch away from a long build and find out when it's done. A command finishing in the tab
you're looking at follows the Notifications settings, like any other notification.

Turn it off, or change how long a command must run first (10 s, 1 min — the default — or
10 min), in **Settings → Terminal**. It needs shell integration (see above).

### Customizing Appearance

Terminal appearance — colors, font, cursor style, etc. — is driven by Deepscape's settings, rendered into Ghostty configuration in memory. See [Configuration Files](configuration-files.md#terminal-configuration) for details.

### Environment Variables

Deepscape automatically sets the following environment variables in every embedded terminal session:

| Variable        | Description                                      |
|-----------------|--------------------------------------------------|
| `DS_FOLDER_ID`  | Stable 8-character identifier derived from the project folder path |
| `DS_PORT_BASE`  | Base port number assigned to the project (starts at 5180, increments by 10 per folder) |
| `DS_PATH`       | Full path to the project folder |
| `BROWSER`       | This Deepscape build's `ds`, so tools open web links as Deepscape tabs (see [Opening web links](command-line-interface.md#opening-web-links)); not set if Deepscape was launched with a `BROWSER` of its own |

These are the same values available as macros in browser tab URLs (see [Macro Expansion in URLs](configuration-files.md#macro-expansion-in-urls)). They let each shell session know which Deepscape project it belongs to and what port range it can use — useful when multiple projects are open simultaneously and need unique server ports or hostnames.

For example, a shell script can read `$DS_PORT_BASE` to start a dev server on a project-specific port, or use `$DS_FOLDER_ID` to construct a unique localhost name (e.g. `$DS_FOLDER_ID.localhost`) that keeps local storage and cookies isolated between projects.
