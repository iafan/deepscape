package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io/fs"
	"net/http"
	"strconv"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed web
var webFS embed.FS

var page = template.Must(template.ParseFS(webFS, "web/page.html"))

type server struct {
	token string
	tabs  *pluginkit.ArgsStore
	hn    *client
}

// pageConfig is a tab's args resolved for its page, embedded as `window.HN`.
type pageConfig struct {
	// View is "list" (a feed) or "discussion" (one story's comments).
	View string `json:"view"`
	// Feed is the list's feed: a key of feedLists.
	Feed string `json:"feed"`
	// Layout says where the list opens a story's panes: "stacked" puts the
	// discussion right of the list and the article under it, "columns" puts
	// the article right of the discussion.
	Layout string `json:"layout"`
	// Item is the story a discussion shows.
	Item int `json:"item,omitempty"`
	// Root is the relative path from the page (<uuid>/) back to /<token>/, so
	// every URL the page uses stays relative (the app may be reached through
	// any base URL).
	Root string `json:"root"`
}

// resolve turns a tab's args into its page config; an unrecognized value falls
// back to the default rather than failing the page.
func resolve(args map[string]string) pageConfig {
	cfg := pageConfig{View: "list", Feed: "top", Layout: "stacked", Root: "../"}
	if _, ok := feedLists[args["feed"]]; ok {
		cfg.Feed = args["feed"]
	}
	if args["layout"] == "columns" {
		cfg.Layout = "columns"
	}
	if id, err := strconv.Atoi(args["item"]); err == nil && args["view"] == "discussion" {
		cfg.View, cfg.Item = "discussion", id
	}
	return cfg
}

// Routes, all under /<token>/:
//
//	static/<file>                the pages' own scripts and styles
//	api/stories?feed=&page=      one page of a feed, as JSON
//	api/discussion?id=           a story and its comment tree, as JSON
//	api/last-comment?id=         when a story last got a comment, as JSON
//	<uuid>/?<args>               the app's tab
//	<uuid>/save?<args>           saves args over the tab's own (the list's feed switcher)
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	switch {
	case first == "static":
		s.handleStatic(w, r, rest)
	case first == "api" && rest == "stories":
		s.handleStories(w, r)
	case first == "api" && rest == "discussion":
		s.handleDiscussion(w, r)
	case first == "api" && rest == "last-comment":
		s.handleLastComment(w, r)
	case rest == "":
		s.handlePage(w, r, first)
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
	page.Execute(w, map[string]any{"Root": cfg.Root, "View": cfg.View, "Config": template.JS(config)})
}

// setArgs applies a tab's changed args (the stdin `args` event). A page can show them in
// place — the list another feed, a discussion another story — so the store takes them from
// the event rather than a page load; the page decides whether to update or reload
// (common.js).
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	pluginkit.ArgsChanged(tab, args)
}

// handleSave asks Deepscape to save the query's args over the tab's. The page takes
// them once Deepscape confirms with the stdin `args` event (setArgs).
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

func (s *server) handleStories(w http.ResponseWriter, r *http.Request) {
	page, err := strconv.Atoi(r.URL.Query().Get("page"))
	if err != nil || page < 1 {
		page = 1
	}
	stories, more, err := s.hn.stories(r.Context(), r.URL.Query().Get("feed"), page)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	writeJSON(w, map[string]any{"stories": stories, "more": more})
}

func (s *server) handleDiscussion(w http.ResponseWriter, r *http.Request) {
	id, err := strconv.Atoi(r.URL.Query().Get("id"))
	if err != nil {
		http.Error(w, "bad id", http.StatusBadRequest)
		return
	}
	tree, err := s.hn.discussion(r.Context(), id)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	writeJSON(w, tree)
}

// handleLastComment answers `{"last": <unix seconds>}`, 0 when the story has no comments.
func (s *server) handleLastComment(w http.ResponseWriter, r *http.Request) {
	id, err := strconv.Atoi(r.URL.Query().Get("id"))
	if err != nil {
		http.Error(w, "bad id", http.StatusBadRequest)
		return
	}
	last, err := s.hn.lastComment(r.Context(), id)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	writeJSON(w, map[string]int64{"last": last})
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
