package main

import (
	"fmt"
	"net/http"
	"path/filepath"
	"strings"
	"sync"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"

	"github.com/iafan/deepscape-statusbar/widgets"
)

// server holds all state for the statusbar app. A tab's `widgets` arg lists
// its widgets, `font` and `fontSize` style them, and `path` is the project
// folder they describe, which is watched so the widgets refresh as it changes.
type server struct {
	token   string
	tabs    *pluginkit.ArgsStore
	watcher *watch.Dirs

	mu sync.Mutex
	// widgets holds each open tab's parsed widgets across requests, since
	// widgets cache what they render (git-stats throttles its git runs, which
	// themselves touch the watched folder).
	widgets map[string]tabWidgets
}

// tabWidgets is a tab's parsed widgets and the `widgets` arg they came from.
type tabWidgets struct {
	config string
	list   []widgets.Widget
}

func newServer(tok string) *server {
	s := &server{token: tok, widgets: map[string]tabWidgets{}}
	s.watcher = watch.NewDirs(s.notifyChanged)
	s.tabs = pluginkit.NewArgsStore(s.syncTabs)
	return s
}

// syncTabs brings the parsed widgets and the watched folders in line with the
// open tabs.
func (s *server) syncTabs(all map[string]map[string]string) {
	s.mu.Lock()
	for uuid := range s.widgets {
		if _, ok := all[uuid]; !ok {
			delete(s.widgets, uuid)
		}
	}
	for uuid, args := range all {
		if tw, ok := s.widgets[uuid]; !ok || tw.config != args["widgets"] {
			s.widgets[uuid] = tabWidgets{config: args["widgets"], list: widgets.ParseWidgetConfig(args["widgets"])}
		}
	}
	s.mu.Unlock()

	dirs := make([]string, 0, len(all))
	for _, args := range all {
		dirs = append(dirs, args["path"])
	}
	s.watcher.Set(dirs)
}

// notifyChanged tells each tab whose project folder holds one of the changed
// paths to refetch its widgets.
func (s *server) notifyChanged(paths []string) {
	for uuid, args := range s.tabs.All() {
		dir := args["path"]
		if dir == "" {
			continue
		}
		for _, p := range paths {
			if p == dir || strings.HasPrefix(p, dir+string(filepath.Separator)) {
				pluginkit.TabMessage(uuid, map[string]string{"type": "fetch", "url": "widgets"})
				break
			}
		}
	}
}

// renderTab renders an open tab's widgets; false when the tab isn't open.
func (s *server) renderTab(uuid string) (string, bool) {
	args, ok := s.tabs.Args(uuid)
	if !ok {
		return "", false
	}
	s.mu.Lock()
	list := s.widgets[uuid].list
	s.mu.Unlock()
	return renderWidgets(list, widgets.RenderContext{ProjectDir: args["path"]}), true
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	uuid, sub, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	switch sub {
	case "", "/":
		s.handlePage(w, r, uuid)
	case "widgets":
		s.handleWidgets(w, r, uuid)
	default:
		http.NotFound(w, r)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	args := pluginkit.QueryArgs(r)
	s.tabs.Set(uuid, args)
	inner, _ := s.renderTab(uuid)

	font := args["font"]
	if font == "" {
		font = `"SF Compact Display", sans-serif`
	}
	fontSize := args["fontSize"]
	if fontSize == "" {
		fontSize = "15"
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	fmt.Fprint(w, renderPage(inner, font, fontSize))
}

func (s *server) handleWidgets(w http.ResponseWriter, r *http.Request, uuid string) {
	inner, ok := s.renderTab(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	fmt.Fprint(w, inner)
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := newServer(token)
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove}
	})
}
