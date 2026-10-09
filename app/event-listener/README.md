# Event Listener

A Deepscape plugin app that shows a live log of Deepscape's events — notifications, web page dialogs, terminal programs' status reports — oldest at the top, each with its type, source tab and payload pretty-printed as JSON.

## Build

```
cd app/event-listener && go build -o dist/ds-event-listener .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/event-listener`.

## Args

None.

## How it works

- The manifest subscribes to every event type (`"events": ["*"]`), so Deepscape writes each one to the app's stdin as a `host` event, which `pluginkit` hands to `Hooks.OnHostEvent`.
- The app keeps the last 500 events in memory and numbers them (`seq`). A page gets the log so far embedded at load, then each new event as a `{"type":"event","event":…}` tab message; it skips any `seq` it already shows. Scrolled to the bottom, the page follows new events; scrolled up, it stays put.
- Deepscape runs the app only while one of its tabs is open, so the log covers the time since the first tab opened. Closing the last tab reports `idle`, which lets Deepscape stop the app and drop the log.
