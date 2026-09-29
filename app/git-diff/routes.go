package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

//go:embed web
var webFS embed.FS

var page = template.Must(template.ParseFS(webFS, "web/page.html"))

// server holds the app's tabs: lists of a repository's changed files, and the
// diff panes they open. Each tab's `path` is its repository folder, watched so
// its page refetches as the work tree changes.
type server struct {
	token   string
	tabs    *pluginkit.ArgsStore
	watcher *watch.Dirs
}

func newServer(token string) *server {
	s := &server{token: token}
	s.watcher = watch.NewDirs(s.notifyChanged)
	s.tabs = pluginkit.NewArgsStore(s.syncTabs)
	return s
}

// pageConfig is a tab's args resolved for its page, embedded as `window.GD`.
type pageConfig struct {
	// View is "list" (the changed files) or "diff" (one file's diff).
	View string `json:"view"`
	// Path is the repository folder, which the list passes on to its diff pane.
	Path string `json:"path"`
	// File is the file a diff shows, relative to the repository's top.
	File string `json:"file,omitempty"`
	// Root is the relative path from the page (<uuid>/) back to /<token>/, so
	// every URL the page uses stays relative.
	Root string `json:"root"`
}

func resolve(args map[string]string) pageConfig {
	cfg := pageConfig{View: "list", Path: repoPath(args), Root: "../"}
	if args["view"] == "diff" && args["file"] != "" {
		cfg.View, cfg.File = "diff", args["file"]
	}
	return cfg
}

// repoPath is a tab's repository folder: its `path` arg, with a leading `~`
// expanded, or the project Deepscape launched the app for.
func repoPath(args map[string]string) string {
	path := args["path"]
	if path == "" {
		return os.Getenv("DS_PATH")
	}
	if home, err := os.UserHomeDir(); err == nil {
		if path == "~" {
			return home
		}
		if rest, ok := strings.CutPrefix(path, "~/"); ok {
			return filepath.Join(home, rest)
		}
	}
	return path
}

// syncTabs watches the repository folders the open tabs use.
func (s *server) syncTabs(all map[string]map[string]string) {
	dirs := make([]string, 0, len(all))
	for _, args := range all {
		dirs = append(dirs, repoPath(args))
	}
	s.watcher.Set(dirs)
}

// notifyChanged tells each tab whose repository holds a changed path that
// affects what git reports to refetch.
func (s *server) notifyChanged(paths []string) {
	for tab, args := range s.tabs.All() {
		dir := repoPath(args)
		if dir == "" {
			continue
		}
		for _, p := range paths {
			if (p == dir || strings.HasPrefix(p, dir+string(filepath.Separator))) && affectsStatus(p) {
				pluginkit.TabMessage(tab, map[string]string{"type": "changed"})
				break
			}
		}
	}
}

// affectsStatus reports whether a change to `path` can change what git
// reports. Inside .git only the index (staging), HEAD and the refs (commits,
// branch switches) can; objects, logs and lock files churn on every commit and
// fetch.
func affectsStatus(path string) bool {
	sep := string(filepath.Separator)
	i := strings.Index(path+sep, sep+".git"+sep)
	if i < 0 {
		return true
	}
	rest := strings.TrimPrefix(path[i+len(sep+".git"):], sep)
	return rest == "index" || rest == "HEAD" || rest == "packed-refs" || strings.HasPrefix(rest, "refs"+sep)
}

// Routes, all under /<token>/:
//
//	static/<file>      the pages' own scripts and styles
//	<uuid>/?<args>     the app's tab
//	<uuid>/changes     the tab's repository's changed files, as JSON
//	<uuid>/diff        the diff of the tab's file, as JSON
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	switch {
	case first == "static":
		s.handleStatic(w, r, rest)
	case rest == "":
		s.handlePage(w, r, first)
	case rest == "changes":
		s.handleChanges(w, r, first)
	case rest == "diff":
		s.handleDiff(w, r, first)
	default:
		http.NotFound(w, r)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, tab string) {
	args := pluginkit.QueryArgs(r)
	s.tabs.Set(tab, args)
	cfg := resolve(args)
	config, _ := json.Marshal(cfg)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	page.Execute(w, map[string]any{"Root": cfg.Root, "View": cfg.View, "Config": template.JS(config)})
}

// setArgs applies a tab's changed args (the stdin `args` event). The diff pane
// shows another file in place, and the list another repository, so the store
// takes them from the event rather than a page load (mirrors hackernews).
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	pluginkit.ArgsChanged(tab, args)
}

func (s *server) handleChanges(w http.ResponseWriter, r *http.Request, tab string) {
	args, ok := s.tabs.Args(tab)
	if !ok {
		http.NotFound(w, r)
		return
	}
	sum, err := changes(r.Context(), repoPath(args))
	if err != nil {
		http.Error(w, err.Error(), http.StatusUnprocessableEntity)
		return
	}
	writeJSON(w, sum)
}

func (s *server) handleDiff(w http.ResponseWriter, r *http.Request, tab string) {
	args, ok := s.tabs.Args(tab)
	if !ok {
		http.NotFound(w, r)
		return
	}
	d, err := diff(r.Context(), repoPath(args), args["file"], args["from"])
	if err != nil {
		http.Error(w, err.Error(), http.StatusUnprocessableEntity)
		return
	}
	writeJSON(w, d)
}

func (s *server) handleStatic(w http.ResponseWriter, r *http.Request, file string) {
	sub, _ := fs.Sub(webFS, "web")
	r2 := r.Clone(r.Context())
	r2.URL.Path = "/" + file
	http.FileServerFS(sub).ServeHTTP(w, r2)
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(v)
}
