# log-colorizer

Colorizes Deepscape debug log output for easier reading in a terminal. Timestamps are dimmed, module names (e.g. `WebView:`, `PluginManager:`) get stable per-module colors via hashing, and non-log lines appear in gray.

## Build

```
cd tools/log-colorizer && go build -o dist/log-colorizer .
```

## Usage

Pipe `tail -f` through it:

```
tail -f ~/.deepscape/debug.log | ./tools/log-colorizer/dist/log-colorizer
```

Or use it in a Deepscape terminal tab:

```json
{ "title": "Logs", "app": "terminal", "command": "tail -f ~/.deepscape/debug.log | ./tools/log-colorizer/dist/log-colorizer" }
```
