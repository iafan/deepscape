package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io"
	"net/http"
	"sync"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

//go:embed web
var webFS embed.FS

var drawPage = template.Must(template.ParseFS(webFS, "web/draw.html"))

// maxUpdateSize bounds an update from the page, which carries the whole drawing.
const maxUpdateSize = 256 << 20

type server struct {
	token    string
	tabs     *pluginkit.ArgsStore
	drafts   *draftStore
	settings *settingsStore
	watcher  *watch.Dirs

	// docs holds the open tabs' drawings, keyed by tab.
	docsMu sync.Mutex
	docs   map[string]*document
	// openMu makes finding a tab's draft in use and claiming another one step,
	// for tabs that load at the same time.
	openMu sync.Mutex
}

// newServer returns a server that keeps its drafts and settings in `dir`.
func newServer(token, dir string) *server {
	s := &server{
		token:    token,
		drafts:   &draftStore{dir: dir},
		settings: newSettingsStore(dir),
		docs:     map[string]*document{},
	}
	s.watcher = watch.NewDirs(s.filesChanged)
	s.tabs = pluginkit.NewArgsStore(s.watchFiles)
	return s
}

// Routes, all under /<token>/:
//
//	static/<file>    the page's own scripts and styles
//	<uuid>/?<args>   the app's tab
//	<uuid>/drawing   GET: what the page starts from (see contents)
//	                 POST: a change the page reports (see update)
//	<uuid>/file      GET: what the tab's file holds, and its version
//	                 POST: another file for the tab (see fileChoice)
//	<uuid>/grid      POST: save the grid picked in the page for the next tabs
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
	case rest == "drawing" && r.Method == http.MethodGet:
		s.handleLoad(w, r, first)
	case rest == "drawing" && r.Method == http.MethodPost:
		s.handleUpdate(w, r, first)
	case rest == "file" && r.Method == http.MethodGet:
		s.handleFile(w, r, first)
	case rest == "file" && r.Method == http.MethodPost:
		s.handleFileChoice(w, r, first)
	case rest == "grid" && r.Method == http.MethodPost:
		s.handleGrid(w, r)
	default:
		http.NotFound(w, r)
	}
}

// handlePage serves a tab's page. `root` is the relative path from the page
// (<uuid>/) back to /<token>/, so every URL the page uses stays relative (the
// app may be reached through any base URL).
func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	if err := s.openTab(uuid, pluginkit.QueryArgs(r)); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	config, _ := json.Marshal(s.settings.load())
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	drawPage.Execute(w, map[string]any{"Root": root, "Config": template.JS(config)})
}

func (s *server) handleLoad(w http.ResponseWriter, r *http.Request, uuid string) {
	doc := s.document(uuid)
	if doc == nil {
		http.NotFound(w, r)
		return
	}
	loaded, err := doc.load()
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	pluginkit.WriteJSON(w, loaded)
}

func (s *server) handleUpdate(w http.ResponseWriter, r *http.Request, uuid string) {
	doc := s.document(uuid)
	if doc == nil {
		http.NotFound(w, r)
		return
	}
	var u update
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxUpdateSize)).Decode(&u); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if err := doc.apply(u); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) handleFile(w http.ResponseWriter, r *http.Request, uuid string) {
	args, ok := s.tabs.Args(uuid)
	if !ok || args[fileArg] == "" {
		http.NotFound(w, r)
		return
	}
	data, version, err := readVersion(args[fileArg])
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	pluginkit.WriteJSON(w, map[string]string{"svg": string(data), "version": version})
}

// fileChoice is a file the user picked for the tab: to save the drawing to, when
// it comes with one, else to open, which reloads the page once Deepscape has
// saved the args (see setArgs).
type fileChoice struct {
	Path string `json:"path"`
	update
}

func (s *server) handleFileChoice(w http.ResponseWriter, r *http.Request, uuid string) {
	var choice fileChoice
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxUpdateSize)).Decode(&choice); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if choice.SVG != nil {
		if err := s.saveTo(uuid, choice.Path, choice.update); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
	} else if !s.tabs.Save(uuid, map[string]string{fileArg: choice.Path}) {
		http.NotFound(w, r)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// handleGrid takes a grid's name as the request's body.
func (s *server) handleGrid(w http.ResponseWriter, r *http.Request) {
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
