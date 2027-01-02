# Working in the Terminal Emulator

Any Deepscape tab can be a terminal. Terminals are native, built on Ghostty’s terminal engine
(ghostty.org), so full-screen programs, colors, fonts and mouse support work as they do in a
standalone terminal app. A terminal tab can sit in a split beside a web page, move between windows,
or be part of a layout inside another tab, like any other tab.

To open a terminal tab, press **⌘T** for a new tab and then **T**. To open a new window with a
terminal, press **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T** — the leader key (⌥ Esc by default) followed by T; see [Spatial keyboard
navigation and resizing](../layouts/keyboard-navigation.md).

A new terminal runs your login shell. Where it starts depends on its window:

- A window opened from a project’s workspace config (with `ds open`, see [The `ds` CLI
  tool](../automation/ds-cli.md)) belongs to that **project**. Its terminals start in the project
  folder and get a few variables describing the project (see [Environment
  variables](#environment-variables)).
- Any other window’s terminals start in your home folder.

## In this section

- [Pinned tabs with pre-configured commands](pinned-tabs.md) — dev servers, log tails and agents,
  run on demand.
- [Configuration options](configuration.md) — where terminal settings live.
- [Keyboard shortcuts](keyboard-shortcuts.md) — terminal shortcuts and Option as Alt.

## Shell integration

A terminal only sees a stream of text, so it can’t tell on its own where a prompt starts, which
folder the shell is in, or when a command finishes. **Shell integration** is a small script that
tells it. Terminals running **zsh, bash, fish, elvish or nushell** load it automatically — there’s
nothing to add to your shell’s startup files. These features depend on it:

- **A restored terminal reopens in the folder its shell was last in.**
- **Command-finished notifications** — when a command runs for a while and then finishes, you get
  a notification saying whether it succeeded, how long it took and where it ran. Set it up in
  **Settings → Terminal → Notify when a command finishes** (on) and **Only for commands running at
  least** (1 minute).
- **The cursor turns into a bar at the prompt** when **Settings → Terminal → Cursor shape** is
  **Auto**.
- **⌘↑ and ⌘↓ jump between prompts** in the scrollback.
- **Deepscape’s own `ds` command comes first on your `PATH`** (see [The `ds` CLI tool](../automation/ds-cli.md)).

Other shells, and commands that aren’t shells, work normally without these.

## Program status notifications

Programs that support the **program status protocol** (OSC 7501) — build tools, deploy scripts,
coding agents — can tell the terminal what they’re doing. When one reports that it **needs you**
(permission to go ahead, an answer to a question, or a sign-in), that it’s **done**, or that it
**failed**, you get a notification with the program’s own message. Notifications follow the same
rules as other terminal notifications: a terminal you’re already looking at doesn’t interrupt
you unless **Notify even when the tab is active** is on in the notification settings.

## Links

Hold **⌘** and point at a URL in the output to underline it and see its address; **⌘-click**
opens it in a new browser tab of the same window. Programs that open web pages through the
`BROWSER` environment variable (such as `gh`) open them as Deepscape tabs too.

Full-screen programs that capture the mouse — editors, pagers, TUI apps — receive clicks
themselves. Hold **⌘⇧** to take the mouse back: links are underlined again and ⌘⇧-click opens them.
With **Settings → Terminal → Highlight links in full-screen programs** (experimental) on, pointing
at a link in such a program shows its address without holding any keys.

A hyperlink a program prints can show different text from where it leads, so one to anything other
than a web page — an email address, a local file, another app’s link — shows its full address and
asks before opening. Addresses and file paths that appear as plain text in the output open right
away: a file or folder in its default app, a relative path looked up from the shell’s current
folder. A path followed by a line number, as compilers and `grep -n` print it (`main.swift:12` or
`main.swift:12:5`), opens the file.

To open a link without the mouse, press <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> **N**: every URL, file path and hyperlink
on screen gets a letter label, and typing a label opens that link as ⌘-click would. Hold **⇧**
on the last letter to copy the link’s address instead. This works in full-screen programs too.
See [Vim-like navigation](../browser/vim-like-navigation.md#in-a-terminal).

## Clipboard safety

A terminal asks before two kinds of clipboard access:

- **Unsafe pastes.** Pasted text with line breaks (when the program hasn’t asked for bracketed
  paste) or control characters could run commands the moment it lands, so Deepscape shows it and
  asks first. Turn this off with **Settings → Terminal → Confirm unsafe pastes**.
- **Programs reading the clipboard.** A program — even one on a remote host over SSH — can ask the
  terminal for your clipboard. **Settings → Terminal → Programs reading the clipboard** chooses
  **Ask** (the default), **Allow** or **Deny**.

## When the shell exits

When an interactive shell exits — `exit`, or ⌃D — the tab starts a fresh shell in its place. A tab
running a command behaves as described in [Pinned tabs with pre-configured commands](pinned-tabs.md).

## Environment variables

Every terminal gets three variables from Deepscape:

| Variable | Value |
|---|---|
| `TERM_HOST` | `Deepscape`, so scripts can tell where they run |
| `DS_SOCKET` | The path of Deepscape’s control socket (see [Letting programs control Deepscape](../automation/control-socket.md)). It’s set even while the socket is off |
| `BROWSER` | Deepscape’s `ds` command, so programs that open web pages through `BROWSER` (such as `gh`) open them as Deepscape tabs. A `BROWSER` you set yourself takes precedence |

A terminal in a project window also gets two variables describing the project:

| Variable | Value |
|---|---|
| `DS_PATH` | The project folder |
| `DS_FOLDER_ID` | A short id made from the project folder’s path; the same folder always gets the same id |

### Ports for dev servers

Two projects whose dev servers use the same port can’t run at the same time. To avoid that, a tab can have
ports of its own: a layout that asks for them gets 10 free ports each time it’s opened, and every terminal
inside that tab can find them in these variables:

| Variable | Value |
|---|---|
| `DS_PORT_BASE` | The tab’s first port, such as 7200 |
| `DS_PORT_1` … `DS_PORT_9` | The next nine, such as 7201 … 7209, for projects with several servers |

A browser tab uses the same names in its address, in double braces. For example, a tab holding these two,
side by side, always shows its own server:

- a terminal running `npm run dev -- --port $DS_PORT_BASE`
- a browser at `http://localhost:{{DS_PORT_BASE}}`

Open a second copy of the layout for another project, and it gets other ports. A tab keeps its ports when
Deepscape restarts, unless another program has started using them; then it gets new ones, and the
addresses in it follow. [Ports](../technical/config-file-format.md#ports) describes how to ask for them
in a layout file.

## SSH to older hosts

Deepscape’s terminal identifies itself as `xterm-ghostty`, and `ssh` passes that on. Hosts that
don’t know it report an unknown terminal type, and `clear`, `vim`, `less` or `tmux` may misbehave
there. Fix a host either way:

- Install the terminal’s description on it once, from a Deepscape terminal:

  ```sh
  infocmp -x xterm-ghostty | ssh host -- tic -x -
  ```

- Or fall back to a widely known type by adding `SetEnv TERM=xterm-256color` to the host’s entry
  in `~/.ssh/config`.

## A shorter prompt

In zsh, add this line to `~/.zshrc` to name the project folder `~.`:

```sh
hash -d .=$DS_PATH
```

Prompts then show paths inside the project as `~./src` instead of the full path, and `cd ~.`
jumps back to the project from anywhere.

Next: [Pinned Tabs with Pre-configured Commands](pinned-tabs.md)
