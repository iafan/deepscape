# Automation

You arrange windows and tabs by hand most of the time. When the same arrangement comes up every day,
or a script or coding agent needs to show you something, a program can do it for you.

There are two ways:

- **The `ds` command** opens whole windows from a file that describes them, and opens links as tabs.
  Run it from any terminal, script or alias. It works without any setup in Deepscape.
- **The control socket** lets a running program see the windows you have open and work with single
  tabs: open, edit, move and close them, or save their layouts. It’s off until you turn it on, and
  Deepscape asks you about each program that connects.

Use `ds` to set up a workspace, and the socket to change one that’s already open.

## In this section

- [The `ds` CLI tool](ds-cli.md) — opening workspaces and links from the command line, and which
  Deepscape it talks to.
- [Letting programs control Deepscape](control-socket.md) — turning the socket on, what a program is
  allowed to do, and the commands it can use.

Next: [The `ds` CLI Tool](ds-cli.md)
