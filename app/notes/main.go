package main

import (
	"embed"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/document"
)

//go:embed frontend/dist/*
var frontendFS embed.FS

// server serves the notes app. A tab's note is its document.
type server struct {
	token  string
	notes  *document.Store
	page   []byte
	assets http.Handler
}

func newServer(token, draftDir string) (*server, error) {
	// Strip the "frontend/dist" prefix so files are served from root.
	sub, err := fs.Sub(frontendFS, "frontend/dist")
	if err != nil {
		return nil, err
	}
	page, err := fs.ReadFile(sub, "index.html")
	if err != nil {
		return nil, err
	}
	return &server{
		token:  token,
		notes:  document.NewStore(draftDir, ".md"),
		page:   page,
		assets: http.FileServerFS(sub),
	}, nil
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// Serve static assets without token auth.
	if strings.HasPrefix(r.URL.Path, "/assets/") {
		s.assets.ServeHTTP(w, r)
		return
	}

	uuid, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	if rest == "" {
		s.notes.Open(uuid, pluginkit.QueryArgs(r))
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(s.page)
	} else if !s.notes.Serve(w, r, uuid, rest) {
		http.NotFound(w, r)
	}
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		home, err := os.UserHomeDir()
		if err != nil {
			pluginkit.Error("no home folder to keep drafts in: " + err.Error())
			os.Exit(1)
		}
		srv, err := newServer(token, filepath.Join(home, ".deepscape", "notes"))
		if err != nil {
			pluginkit.Error("frontend not found: " + err.Error())
			os.Exit(1)
		}
		return srv, srv.notes.Hooks()
	})
}
