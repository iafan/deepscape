# List of Processes

Deepscape is one app, but its content runs in many processes. **Deepscape → Show Processes** opens a
live list of all of them, with each one’s CPU, memory and process ID and the totals at the bottom.
Rows are named after where the process lives in your layout — the tabs a web process renders, or
the window and tab path of a terminal — so you can tell which tab is using what.

## What runs

| Process | One per | Notes |
|---|---|---|
| **Deepscape** | app | The windows, tab bars, terminals’ rendering and everything native |
| **WebKit WebContent** | web page (roughly) | Runs a browser or app tab’s page. Suspending or recycling a tab ends or replaces its process |
| **WebKit Networking** | app | All network traffic for web pages |
| **WebKit GPU** | app | Graphics and media for web pages |
| **Your shells and their programs** | terminal tab | Started by Deepscape in each terminal; they end when the tab closes |
| **Plugin apps** | app, per project | Started when a tab needs the app, stopped about five seconds after its last tab closes |
| **`ds`** | command | Runs only while a `ds` command does its job |

The WebKit helpers are started by macOS on Deepscape’s behalf, so they don’t appear as Deepscape’s
children in a process tree; Show Processes finds them the way Activity Monitor groups them under
the app that owns them.

## Plugin app processes

Each plugin app runs as its own local web server, started on demand with a free port and a
private token, one instance per project that uses it. When Deepscape quits — even if it’s killed —
each app notices its input closing and exits, so no app outlives Deepscape. A rebuilt app
executable is restarted automatically and its tabs refreshed.

## When something goes wrong

- A web page whose process crashes, or that macOS unloads to free memory, shows a card explaining
  what happened, and reloads when you open it.
- The session log records memory-pressure warnings and WebKit helper processes being restarted (see
  [Session log](../storage/session-log.md)), which helps explain a freeze after the fact.

Next: [Memory-based Alerts and Suspension](memory.md)
