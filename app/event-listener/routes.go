package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"net/http"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed web
var webFS embed.FS

var eventsPage = template.Must(template.ParseFS(webFS, "web/events.html"))

type server struct {
	token string
	tabs  *pluginkit.ArgsStore
	log   eventLog
}

// Routes, all under /<token>/:
//
//	static/<file>  the page's own scripts and styles
//	<uuid>/        the app's tab
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	if first == "static" {
		pluginkit.ServeEmbedded(w, r, webFS, "web", rest)
		return
	}
	if rest != "" {
		http.NotFound(w, r)
		return
	}
	s.handleEvents(w, r, first)
}

// handleEvents serves a tab's page with the log so far embedded; later events
// arrive as tab messages. The tab is registered before the snapshot, so an
// event between the two reaches the page both ways, and the page drops the
// copy by its seq. `root` is the relative path from the page (<uuid>/) back to
// /<token>/, so every URL the page uses stays relative.
func (s *server) handleEvents(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	s.tabs.Set(uuid, pluginkit.QueryArgs(r))
	config, _ := json.Marshal(map[string]any{"events": s.log.snapshot()})
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	eventsPage.Execute(w, map[string]any{"Root": root, "Config": template.JS(config)})
}
