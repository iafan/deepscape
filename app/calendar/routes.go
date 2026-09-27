package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io/fs"
	"net/http"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed web
var webFS embed.FS

var calendarPage = template.Must(template.ParseFS(webFS, "web/calendar.html"))

type server struct {
	token string
	tabs  *pluginkit.ArgsStore
}

// Routes, all under /<token>/:
//
//	static/<file>   the page's own scripts and styles
//	<uuid>/?<args>  the app's tab
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	if first == "static" {
		s.handleStatic(w, r, rest)
		return
	}
	if rest != "" {
		http.NotFound(w, r)
		return
	}
	s.handleCalendar(w, r, first)
}

// handleCalendar serves a tab's page. `root` is the relative path
// from the page (<uuid>/) back to /<token>/, so every URL the page uses stays
// relative (the app may be reached through any base URL).
func (s *server) handleCalendar(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	args := pluginkit.QueryArgs(r)
	s.tabs.Set(uuid, args)
	config, _ := json.Marshal(map[string]any{"state": resolve(args)})
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	calendarPage.Execute(w, map[string]any{"Root": root, "Config": template.JS(config)})
}

func (s *server) handleStatic(w http.ResponseWriter, r *http.Request, file string) {
	sub, _ := fs.Sub(webFS, "web")
	r2 := r.Clone(r.Context())
	r2.URL.Path = "/" + file
	http.FileServerFS(sub).ServeHTTP(w, r2)
}
