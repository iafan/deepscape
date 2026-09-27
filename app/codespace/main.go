package main

import (
	"embed"
	"io/fs"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

//go:embed frontend/dist/*
var frontendFS embed.FS

// server holds all state for the codespace app. A tab's `file` arg is the file
// it shows; the folders of the open tabs' files are watched, so a tab refetches
// its file when it changes.
type server struct {
	token   string
	tabs    *pluginkit.ArgsStore
	assets  http.Handler
	watcher *watch.Dirs
}

func newServer(tok string) *server {
	sub, err := fs.Sub(frontendFS, "frontend/dist")
	if err != nil {
		log.Fatalf("failed to create sub FS: %v", err)
	}

	s := &server{token: tok, assets: http.FileServer(http.FS(sub))}
	s.watcher = watch.NewDirs(s.notifyFiles)
	s.tabs = pluginkit.NewArgsStore(s.watchTabs)
	return s
}

// watchTabs watches the folder of every open tab's file.
func (s *server) watchTabs(all map[string]map[string]string) {
	dirs := make([]string, 0, len(all))
	for _, args := range all {
		dirs = append(dirs, filepath.Dir(args["file"]))
	}
	s.watcher.Set(dirs)
}

// notifyFiles tells each tab showing one of the changed files to refetch it.
func (s *server) notifyFiles(paths []string) {
	for uuid, args := range s.tabs.All() {
		if slices.Contains(paths, args["file"]) {
			pluginkit.TabMessage(uuid, map[string]string{"type": "fetch", "url": "load"})
		}
	}
}

// filePath returns the file a tab shows; false when the tab isn't open.
func (s *server) filePath(uuid string) (string, bool) {
	args, ok := s.tabs.Args(uuid)
	return args["file"], ok
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/assets/") {
		s.assets.ServeHTTP(w, r)
		return
	}

	uuid, sub, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	switch sub {
	case "", "/":
		s.handlePage(w, r, uuid)
	case "load":
		s.handleLoad(w, r, uuid)
	default:
		http.NotFound(w, r)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	args := pluginkit.QueryArgs(r)
	if args["file"] == "" {
		http.Error(w, "missing file param", http.StatusBadRequest)
		return
	}

	s.tabs.Set(uuid, args)

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	data, err := frontendFS.ReadFile("frontend/dist/index.html")
	if err != nil {
		http.Error(w, "frontend not found", http.StatusInternalServerError)
		return
	}
	w.Write(data)
}

func (s *server) handleLoad(w http.ResponseWriter, r *http.Request, uuid string) {
	filePath, ok := s.filePath(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Type", "application/json; charset=utf-8")

	data, err := os.ReadFile(filePath)
	if err != nil {
		http.Error(w, "failed to read file", http.StatusInternalServerError)
		return
	}
	w.Write(data)
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := newServer(token)
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove}
	})
}
