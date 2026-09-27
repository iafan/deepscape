package main

import (
	"embed"
	"io"
	"io/fs"
	"log"
	"net/http"
	"os"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed frontend/dist/*
var frontendFS embed.FS

// server holds all state for the notes app. A tab's `file` arg is the note it
// edits.
type server struct {
	token  string
	tabs   *pluginkit.ArgsStore
	assets http.Handler
}

func newServer(tok string) *server {
	// Strip the "frontend/dist" prefix so files are served from root.
	sub, err := fs.Sub(frontendFS, "frontend/dist")
	if err != nil {
		log.Fatalf("failed to create sub FS: %v", err)
	}

	return &server{
		token:  tok,
		tabs:   pluginkit.NewArgsStore(nil),
		assets: http.FileServer(http.FS(sub)),
	}
}

// filePath returns the note a tab edits; false when the tab isn't open.
func (s *server) filePath(uuid string) (string, bool) {
	args, ok := s.tabs.Args(uuid)
	return args["file"], ok
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// Serve static assets without token auth.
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
	case "save":
		s.handleSave(w, r, uuid)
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

	// Serve index.html from embedded frontend.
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

	w.Header().Set("Content-Type", "text/plain; charset=utf-8")

	data, err := os.ReadFile(filePath)
	if err != nil {
		// File doesn't exist yet — return empty content.
		w.Write([]byte(""))
		return
	}
	w.Write(data)
}

func (s *server) handleSave(w http.ResponseWriter, r *http.Request, uuid string) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}

	filePath, ok := s.filePath(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}

	body, err := io.ReadAll(r.Body)
	if err != nil {
		http.Error(w, "failed to read body", http.StatusInternalServerError)
		return
	}

	if err := os.WriteFile(filePath, body, 0644); err != nil {
		log.Printf("save error: %v", err)
		http.Error(w, "failed to save", http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := newServer(token)
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove}
	})
}
