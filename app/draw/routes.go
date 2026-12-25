package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io"
	"net/http"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/document"
)

//go:embed web
var webFS embed.FS

var drawPage = template.Must(template.ParseFS(webFS, "web/draw.html"))

// server serves the app's pages. A tab's drawing is its document.
type server struct {
	token    string
	drawings *document.Store
	images   *imageStore
	settings *settingsStore
}

// Routes, all under /<token>/:
//
//	static/document/<file>  the document package's page scripts
//	static/<file>           the page's own scripts and styles
//	<uuid>/?<args>          the app's tab
//	<uuid>/grid             POST: save the grid picked in the page for the next tabs
//	<uuid>/image            POST: an image pasted into the drawing; answers its id
//	<uuid>/image/<id>       an image's data
//	<uuid>/<name>           the tab's document (see serveDocument)
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	if first == "static" {
		if script, ok := strings.CutPrefix(rest, "document/"); ok {
			document.ServeScript(w, r, script)
		} else {
			pluginkit.ServeEmbedded(w, r, webFS, "web", rest)
		}
		return
	}
	switch {
	case rest == "":
		s.handlePage(w, r, first)
	case rest == "grid":
		s.handleGrid(w, r)
	default:
		s.serveTab(w, r, first, rest)
	}
}

// serveTab serves what belongs to an open tab's drawing.
func (s *server) serveTab(w http.ResponseWriter, r *http.Request, tab, name string) {
	images := s.images.of(tab)
	if images == nil {
		http.NotFound(w, r)
		return
	}
	if name == "image" {
		handleNewImage(w, r, images)
	} else if id, ok := strings.CutPrefix(name, "image/"); ok {
		handleImage(w, r, images, id)
	} else {
		s.serveDocument(w, r, tab, name, images)
	}
}

// handlePage serves a tab's page. `root` is the relative path from the page
// (<uuid>/) back to /<token>/, so every URL the page uses stays relative (the
// app may be reached through any base URL).
func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	s.drawings.Open(uuid, pluginkit.QueryArgs(r))
	s.images.open(uuid)
	config, _ := json.Marshal(s.settings.load())
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	drawPage.Execute(w, map[string]any{"Root": root, "Config": template.JS(config)})
}

// handleGrid takes a grid's name as the request's body.
func (s *server) handleGrid(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	body, _ := io.ReadAll(io.LimitReader(r.Body, 64))
	grid := string(body)
	if !grids[grid] {
		http.Error(w, "unknown grid", http.StatusBadRequest)
		return
	}
	if err := s.settings.save(settings{Grid: grid}); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
