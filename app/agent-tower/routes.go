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

var towerPage = template.Must(template.ParseFS(webFS, "web/tower.html"))

type server struct {
	token string
	tabs  *pluginkit.ArgsStore
	tower *tower
}

// Routes, all under /<token>/:
//
//	static/<file>   the page's own scripts and styles
//	<uuid>/?<args>  the app's tab, or a window's wallpaper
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
	s.handleTower(w, r, first)
}

// handleTower serves a tab's page with the tenants so far embedded; later
// changes arrive as tab messages, each carrying the whole tower, so one that
// races the page load only repeats what the page shows. `root` is the
// relative path from the page (<uuid>/) back to /<token>/, so every URL the
// page uses stays relative.
func (s *server) handleTower(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	args := pluginkit.QueryArgs(r)
	s.tabs.Set(uuid, args)
	config, _ := json.Marshal(map[string]any{"settings": resolve(args), "tenants": s.tower.snapshot()})
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	towerPage.Execute(w, map[string]any{"Root": root, "Config": template.JS(config)})
}
