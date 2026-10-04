package main

import (
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
)

// Routes, all under /<token>/:
//
//	static/<file>    the views' script and stylesheet
//	<uuid>/?<args>   the app's tab
//	<uuid>/raw       the previewed file itself; ?max=<bytes> cuts it short
//	<uuid>/<path>    a file beside the previewed one (its images, scripts, styles)
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	uuid, sub, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	if uuid == "static" {
		pluginkit.ServeEmbedded(w, r, frontendFS, "frontend/dist", sub)
		return
	}

	switch sub {
	case "", "/":
		s.handlePage(w, r, uuid)
	case "raw":
		s.handleRaw(w, r, uuid)
	default:
		s.handleFile(w, r, uuid, sub)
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
	w.Header().Set("Cache-Control", "no-store")
	fmt.Fprint(w, pageFor(args["file"]))
}

// handleRaw serves the previewed file, typed by its extension. With `max`, a longer file is
// cut to its first `max` bytes, and X-Preview-Size gives its full size (the source view's
// limit, frontend/src/code.ts).
func (s *server) handleRaw(w http.ResponseWriter, r *http.Request, uuid string) {
	filePath, ok := s.filePath(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	max, _ := strconv.ParseInt(r.URL.Query().Get("max"), 10, 64)
	info, err := os.Stat(filePath)
	if err != nil || max <= 0 || info.Size() <= max {
		http.ServeFile(w, r, filePath)
		return
	}
	f, err := os.Open(filePath)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer f.Close()
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("X-Preview-Size", strconv.FormatInt(info.Size(), 10))
	io.CopyN(w, f, max)
}

func (s *server) handleFile(w http.ResponseWriter, r *http.Request, uuid, sub string) {
	filePath, ok := s.filePath(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}

	// Resolve the requested path relative to the previewed file's directory.
	baseDir := filepath.Dir(filePath)
	requested := filepath.Join(baseDir, sub)

	// Path traversal protection: ensure resolved path is under baseDir.
	absRequested, err := filepath.Abs(requested)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	absBase, err := filepath.Abs(baseDir)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	if !strings.HasPrefix(absRequested, absBase+string(filepath.Separator)) {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Cache-Control", "no-store")
	http.ServeFile(w, r, absRequested)
}
