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
//	static/<file>        the views' script and stylesheet
//	<uuid>/?<args>       the app's tab
//	<uuid>/raw           the previewed file itself; ?max=<bytes> cuts it short
//	<uuid>/@root/<path>  a file under the tab's root (rootOf): a framed file, and what it
//	                     loads by relative path; a Markdown file's images
//	<uuid>/<path>        a file beside the previewed one: what a Markdown file links to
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

	switch {
	case sub == "" || sub == "/":
		s.handlePage(w, r, uuid)
	case sub == "raw":
		s.handleRaw(w, r, uuid)
	case strings.HasPrefix(sub, rootRoute):
		s.handleFile(w, r, uuid, rootOf, strings.TrimPrefix(sub, rootRoute))
	default:
		s.handleFile(w, r, uuid, fileFolderOf, sub)
	}
}

// rootRoute prefixes a path under the tab's root. A framed file loads through it (framePage), so
// its URL has the file's folders for `../` to climb. So do a Markdown file's images
// (frontend/src/markdown.ts): resolved against the page's URL, a `/…` path would leave the
// app's /<token>/, and a `../` path the tab's <uuid>/.
const rootRoute = "@root/"

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	args := pluginkit.QueryArgs(r)
	if args["file"] == "" {
		http.Error(w, "missing file param", http.StatusBadRequest)
		return
	}
	s.tabs.Set(uuid, args)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	fmt.Fprint(w, pageFor(args))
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
	max, _ := strconv.ParseInt(r.URL.Query().Get("max"), 10, 64)
	info, err := os.Stat(filePath)
	if err != nil || max <= 0 || info.Size() <= max {
		serveFile(w, r, filePath)
		return
	}
	f, err := os.Open(filePath)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer f.Close()
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("X-Preview-Size", strconv.FormatInt(info.Size(), 10))
	io.CopyN(w, f, max)
}

// handleFile serves `rel`, resolved against the folder `base` picks from the tab's args. Only a
// file under the tab's root is served, so no path reaches beyond the folder the tab was given.
func (s *server) handleFile(w http.ResponseWriter, r *http.Request, uuid string,
	base func(args map[string]string) string, rel string) {
	args, ok := s.tabs.Args(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}
	requested, err := filepath.Abs(filepath.Join(base(args), filepath.FromSlash(rel)))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	root, err := filepath.Abs(rootOf(args))
	if err != nil || requested == root || !within(root, requested) {
		http.NotFound(w, r)
		return
	}

	serveFile(w, r, requested)
}

// serveFile serves a file as it is on disk, typed by its extension.
func serveFile(w http.ResponseWriter, r *http.Request, path string) {
	w.Header().Set("Cache-Control", "no-store")
	// macOS's type table names FLAC audio/x-flac, which WebKit refuses to play.
	if strings.EqualFold(filepath.Ext(path), ".flac") {
		w.Header().Set("Content-Type", "audio/flac")
	}
	// http.ServeFile redirects a URL ending in /index.html to its folder, which here is the
	// tab's own page or a 404. It takes nothing else from the URL's path.
	if strings.HasSuffix(r.URL.Path, "/index.html") {
		r = r.Clone(r.Context())
		r.URL.Path = "/"
	}
	http.ServeFile(w, r, path)
}
