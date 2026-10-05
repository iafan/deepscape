// Package pluginkit implements the Deepscape plugin-app protocol shared by the
// apps under app/ (see docs/webapi/plugin-apps.md): the launch flags, the JSON-line
// events on stdout and stdin, and the /<token>/... URL layout.
package pluginkit

import (
	"encoding/json"
	"fmt"
	"sync"
)

// stdoutMu keeps lines written from concurrent goroutines (HTTP handlers,
// file watchers, the stdin loop) from interleaving, which would corrupt the
// line-delimited stream Deepscape parses.
var stdoutMu sync.Mutex

// Emit writes one JSON line to stdout, the channel Deepscape reads lifecycle
// events, tab messages and saved args from.
func Emit(v any) {
	b, _ := json.Marshal(v)
	stdoutMu.Lock()
	defer stdoutMu.Unlock()
	fmt.Println(string(b))
}

// Status reports an app-wide lifecycle status. `Run` reports "ready"; an app
// reports "idle" when its last session closes, which lets Deepscape stop it.
func Status(status string) {
	Emit(map[string]string{"status": status})
}

// PropertiesChanged tells Deepscape that the app's runtime properties (see
// Property) went stale, so open Edit and Personalize dialogs ask for them again.
func PropertiesChanged() {
	Emit(map[string]string{"status": "properties-changed"})
}

// Info writes a message that Deepscape only records in its session log.
func Info(msg string) {
	Emit(map[string]string{"status": "info", "message": msg})
}

// Error reports an app-wide error; Deepscape marks the app's instance failed.
func Error(msg string) {
	Emit(map[string]string{"status": "error", "message": msg})
}

// TabMessage pushes `message` to the web view of the tab `tab`, which receives
// it as a `message` event (`window.postMessage`).
func TabMessage(tab string, message any) {
	Emit(map[string]any{"tab": tab, "message": message})
}

// SaveArgs asks Deepscape to save `args` (the complete set) as the tab's args,
// as if edited in its Edit dialog. Deepscape confirms with the stdin `args`
// event, so an app updates its session there rather than here, and never shows
// settings as saved that weren't.
func SaveArgs(tab string, args map[string]string) {
	Emit(map[string]any{"tab": tab, "args": args})
}

// ArgsChanged tells a tab's page that the tab's args changed. The page reloads
// itself on the new query (`location.replace`): its content is built from the
// args at load, and Deepscape leaves the page's URL to the page. It is `Run`'s
// default handling of the stdin `args` event.
func ArgsChanged(tab string, args map[string]string) {
	TabMessage(tab, map[string]string{"type": "args", "query": EncodeQuery(args)})
}
