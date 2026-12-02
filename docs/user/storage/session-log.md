# Session Log

Deepscape writes a running log of what it does to `~/.deepscape/session.log`: windows and tabs
opening and closing, sessions saved and restored, settings and filter lists reloading, plugin apps
starting and stopping, memory pressure and tabs suspended, and errors. Each line starts with a
timestamp to the millisecond and the part of the app that wrote it:

```
15:19:42.118: SessionManager: restored 4 of 4 window(s)
15:19:42.903: AdBlockManager: ready — 3 list(s) from cache (9 file(s), unchanged) — total 120ms
```

The log is cleared each time Deepscape launches, so it covers only the current run. It contains
the titles and addresses of pages you open, so look it over before sharing it.

## When it helps

- **Something didn’t load or apply** — a config, a keymap, a filter list or a terminal setting that
  Deepscape rejected says why here.
- **A freeze or a crash of a web page** — memory-pressure warnings and WebKit helper processes
  restarting are logged as they happen.
- **Reporting a problem** — attaching the log (or the part around the problem) shows the sequence of
  events that led to it.

## When Deepscape quits on its own

If Deepscape exits without being asked to quit, it adds an entry to `~/.deepscape/exit-trace.log`
saying where in the app this happened. macOS doesn’t write a crash report for this kind of exit, so
attach this file when you report one. Earlier entries are kept.

A development build writes `~/.deepscape/session-debug.log` and `~/.deepscape/exit-trace-debug.log`
instead, so the two never mix.

Next: [Technical Topics](../technical/README.md)
