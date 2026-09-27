package main

import (
	"embed"
	"encoding/json"
	"html/template"
	"io/fs"
	"net/http"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed web
var webFS embed.FS

var wallpaperPage = template.Must(template.ParseFS(webFS, "web/wallpaper.html", "web/preview.html"))

type server struct {
	token    string
	packs    *packRegistry
	sessions *sessionStore
}

// Routes, all under /<token>/:
//
//	properties?<args>         runtime properties: the pack and wallpaper choices
//	pack/<pack>/<path>        a pack's files
//	static/<file>             the wallpaper page's own scripts and styles
//	<uuid>/?<args>            the app's tab: the wallpaper with the preview controls
//	<uuid>/save               POST: save the preview controls' picks as the tab's args
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	switch first {
	case "properties":
		s.handleProperties(w, r)
	case "pack":
		s.handlePack(w, r, rest)
	case "static":
		s.handleStatic(w, r, rest)
	default:
		switch rest {
		case "":
			s.handleWallpaper(w, r, first)
		case "save":
			s.handleSave(w, r, first)
		default:
			http.NotFound(w, r)
		}
	}
}

// handleWallpaper serves the page that shows a session's wallpaper. `root` is
// the relative path from the page (<uuid>/) back to /<token>/, so every URL the
// page builds stays relative (the app may be reached through any base URL).
func (s *server) handleWallpaper(w http.ResponseWriter, r *http.Request, uuid string) {
	const root = "../"
	args := pluginkit.QueryArgs(r)
	state := s.sessions.open(uuid, args)
	config, _ := json.Marshal(map[string]any{"state": state, "root": root, "tab": uuid})
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	wallpaperPage.Execute(w, map[string]any{"Root": root, "Config": template.JS(config)})
}

// savableArgs are the args the preview controls may save; anything else in the
// request is ignored.
var savableArgs = map[string]bool{"pack": true, "wallpaper": true, "auto": true, "time": true}

// handleSave takes the preview controls' picks as a JSON object of args and
// asks Deepscape to save them over the tab's args (see `pluginkit.ArgsStore.Save`).
func (s *server) handleSave(w http.ResponseWriter, r *http.Request, uuid string) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	var body map[string]string
	if json.NewDecoder(r.Body).Decode(&body) != nil {
		http.Error(w, "expected a JSON object of string args", http.StatusBadRequest)
		return
	}
	changes := map[string]string{}
	for k, v := range body {
		if savableArgs[k] {
			changes[k] = v
		}
	}
	if !s.sessions.tabs.Save(uuid, changes) {
		http.NotFound(w, r)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// handleProperties lists the choices for the `pack` and `wallpaper`
// properties, which the manifest declares without any. The wallpaper list
// follows the `pack` arg, so the dialog re-asks when the pack changes.
func (s *server) handleProperties(w http.ResponseWriter, r *http.Request) {
	packs := pluginkit.Property{Key: "pack"}
	for _, p := range s.packs.list() {
		packs.Options = append(packs.Options, pluginkit.Option{Value: p.ID, Label: p.Name})
	}
	wallpapers := pluginkit.Property{Key: "wallpaper"}
	if p := s.sessions.packFor(r.URL.Query().Get("pack")); p != nil {
		for _, wp := range p.Wallpapers {
			wallpapers.Options = append(wallpapers.Options, pluginkit.Option{Value: wp.ID, Label: wp.Title})
		}
	}
	pluginkit.ServeProperties(w, []pluginkit.Property{packs, wallpapers})
}

// handlePack serves a file from a pack. No caching: a development pack's
// files change under the same URLs.
func (s *server) handlePack(w http.ResponseWriter, r *http.Request, rest string) {
	id, file, ok := strings.Cut(rest, "/")
	if !ok {
		http.Redirect(w, r, id+"/", http.StatusMovedPermanently)
		return
	}
	found := s.packs.serve(id, func(p *pack) {
		w.Header().Set("Cache-Control", "no-cache")
		r2 := r.Clone(r.Context())
		r2.URL.Path = "/" + file
		http.FileServerFS(p.fsys).ServeHTTP(w, r2)
	})
	if !found {
		http.NotFound(w, r)
	}
}

func (s *server) handleStatic(w http.ResponseWriter, r *http.Request, file string) {
	sub, _ := fs.Sub(webFS, "web")
	r2 := r.Clone(r.Context())
	r2.URL.Path = "/" + file
	http.FileServerFS(sub).ServeHTTP(w, r2)
}
