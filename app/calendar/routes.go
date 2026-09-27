package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io/fs"
	"net/http"
	"strings"
)

//go:embed web
var webFS embed.FS

var calendarPage = template.Must(template.ParseFS(webFS, "web/calendar.html"))

type server struct {
	token    string
	sessions *sessionStore
}

// Routes, all under /<token>/:
//
//	static/<file>   the page's own scripts and styles
//	<uuid>/?<args>  the app's tab
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	parts := strings.SplitN(strings.TrimPrefix(r.URL.Path, "/"), "/", 3)
	if len(parts) < 2 || parts[0] != s.token || parts[1] == "" {
		http.NotFound(w, r)
		return
	}
	rest := ""
	if len(parts) > 2 {
		rest = parts[2]
	}

	if parts[1] == "static" {
		s.handleStatic(w, r, rest)
		return
	}
	if rest != "" {
		http.NotFound(w, r)
		return
	}
	s.handleCalendar(w, r, parts[1])
}

// handleCalendar serves the page for a session. `root` is the relative path
// from the page (<uuid>/) back to /<token>/, so every URL the page uses stays
// relative (the app may be reached through any base URL).
func (s *server) handleCalendar(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	args := map[string]string{}
	for key, vals := range r.URL.Query() {
		if len(vals) > 0 {
			args[key] = vals[0]
		}
	}
	config, _ := json.Marshal(map[string]any{"state": s.sessions.open(uuid, args)})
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
