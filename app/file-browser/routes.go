package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"net/http"
	"path/filepath"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

//go:embed web
var webFS embed.FS

var page = template.Must(template.ParseFS(webFS, "web/page.html"))

// server holds the open tabs' args, from which each tab's folder follows: `root` (rootOf),
// `dir` under it (cleanDir) and `hidden`. The folder each tab shows is watched, so its
// listing follows the files as they change.
type server struct {
	token   string
	tabs    *pluginkit.ArgsStore
	watcher *watch.Dirs
}

func newServer(token string) *server {
	s := &server{token: token}
	s.watcher = watch.NewDirs(s.notifyBatch)
	s.tabs = pluginkit.NewArgsStore(s.watchTabs)
	return s
}

// tabFolder is the folder a tab with `args` shows.
func tabFolder(args map[string]string) string {
	return folderPath(rootOf(args), cleanDir(args["dir"]))
}

func (s *server) watchTabs(all map[string]map[string]string) {
	folders := make([]string, 0, len(all))
	for _, args := range all {
		folders = append(folders, tabFolder(args))
	}
	s.watcher.Set(folders)
}

// notifyBatch tells each tab whose folder gained, lost or changed an entry to list it
// again. The watch covers the folder's whole tree, so changes deeper down are skipped.
func (s *server) notifyBatch(paths []string) {
	for tab, args := range s.tabs.All() {
		folder := tabFolder(args)
		for _, p := range paths {
			if p == folder || filepath.Dir(p) == folder {
				pluginkit.TabMessage(tab, map[string]string{"type": "refresh"})
				break
			}
		}
	}
}

// pageConfig is a tab's args resolved for its page, embedded as `window.FB`.
type pageConfig struct {
	// Root is the absolute path of the folder the tab browses.
	Root string `json:"root"`
	// Dir is the folder shown, under Root, slash-separated; "" for Root itself.
	Dir string `json:"dir"`
	// Hidden shows the entries whose names start with a dot.
	Hidden bool `json:"hidden"`
	// Base is the relative path from the page (<uuid>/) back to /<token>/, so every URL the
	// page uses stays relative (the app may be reached through any base URL).
	Base string `json:"base"`
}

func resolve(args map[string]string) pageConfig {
	return pageConfig{Root: rootOf(args), Dir: cleanDir(args["dir"]), Hidden: args["hidden"] == "true", Base: "../"}
}

// Routes, all under /<token>/:
//
//	static/<file>          the page's script and styles
//	<uuid>/?<args>         the app's tab
//	<uuid>/list?dir=       a folder under the tab's root, as JSON
//	<uuid>/save?<args>     saves args over the tab's own (the folder shown, hidden files)
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	switch {
	case first == "static":
		pluginkit.ServeEmbedded(w, r, webFS, "web", rest)
	case rest == "":
		s.handlePage(w, r, first)
	case rest == "list":
		s.handleList(w, r, first)
	case rest == "save":
		s.handleSave(w, r, first)
	default:
		http.NotFound(w, r)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	args := pluginkit.QueryArgs(r)
	s.tabs.Set(uuid, args)
	cfg := resolve(args)
	config, _ := json.Marshal(cfg)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	page.Execute(w, map[string]any{"Base": cfg.Base, "Config": template.JS(config)})
}

// handleList answers `{"dir": <the folder listed>, "entries": [...]}` (see listFolder for
// when the folder listed isn't the one asked for). The folder is under the tab's root, so
// the page can only list what the tab's args allow.
func (s *server) handleList(w http.ResponseWriter, r *http.Request, uuid string) {
	args, ok := s.tabs.Args(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}
	dir, entries, err := listFolder(rootOf(args), r.URL.Query().Get("dir"))
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	pluginkit.WriteJSON(w, map[string]any{"dir": dir, "entries": entries})
}

// setArgs applies a tab's changed args (the stdin `args` event). The page shows another
// folder in place, so the store takes them from the event rather than a page load, and
// the watch moves to the new folder.
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	pluginkit.ArgsChanged(tab, args)
}

// handleSave asks Deepscape to save the query's args over the tab's. The store takes them
// once Deepscape confirms with the stdin `args` event (setArgs).
func (s *server) handleSave(w http.ResponseWriter, r *http.Request, uuid string) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	if !s.tabs.Save(uuid, pluginkit.QueryArgs(r)) {
		http.NotFound(w, r)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
