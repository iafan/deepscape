// radio plays internet radio: a carousel of stations whose YouTube streams,
// videos and playlists play in a hidden browser pane the page owns (see
// docs/webapi/owned-surfaces.md), and whose direct audio streams play in the
// page itself. Its Settings window edits the stations and the stream volume, saved beside
// the binary.
package main

import (
	"embed"
	"encoding/json"
	"errors"
	"html/template"
	"io/fs"
	"net/http"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed web
var webFS embed.FS

var (
	radioPage    = template.Must(template.ParseFS(webFS, "web/radio.html"))
	settingsPage = template.Must(template.ParseFS(webFS, "web/settings.html"))
)

type server struct {
	token    string
	tabs     *pluginkit.ArgsStore
	meta     *metaCache
	settings *settingsStore
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := &server{token: token, tabs: pluginkit.NewArgsStore(nil), meta: newMetaCache(),
			settings: newSettingsStore()}
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove, OnArgs: srv.setArgs}
	})
}

// Routes, all under /<token>/:
//
//	static/<file>    the pages' own scripts and styles
//	surfaces/<file>  the content scripts the manifest injects into owned panes
//	meta?url=<url>   a station's canonical URL, kind, title and, on YouTube, channel and thumbnail
//	settings         the saved settings: GET reads, PUT saves, DELETE restores the built-in stations
//	<uuid>/?<args>   the app's tab: the radio, or with view=settings the Settings window
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	switch {
	case first == "static" || first == "surfaces":
		serveFile(w, r, first+"/"+rest)
	case first == "meta" && rest == "":
		s.handleMeta(w, r)
	case first == "settings" && rest == "":
		s.handleSettings(w, r)
	case rest == "":
		s.handlePage(w, r, first)
	default:
		http.NotFound(w, r)
	}
}

// handlePage serves a tab's page. `Root` is the relative path from the page (<uuid>/)
// back to /<token>/, so every URL the page uses stays relative.
func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	args := pluginkit.QueryArgs(r)
	s.tabs.Set(uuid, args)
	page, data := settingsPage, map[string]any{"Root": "../"}
	if args["view"] != "settings" {
		config, _ := json.Marshal(s.player())
		page, data["Config"] = radioPage, template.JS(config)
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	page.Execute(w, data)
}

// handleMeta describes a station URL (see `stationMeta`). A station that can't be reached
// still gets its canonical URL and kind, with an empty title.
func (s *server) handleMeta(w http.ResponseWriter, r *http.Request) {
	meta, err := s.meta.get(r.Context(), r.URL.Query().Get("url"))
	if errors.Is(err, errNotStationURL) {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	writeJSON(w, meta)
}

func (s *server) handleSettings(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
	case http.MethodPut:
		settings := radioSettings{StreamVolume: defaultStreamVolume}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&settings); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		settings.normalize()
		if err := s.settings.save(settings); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		s.broadcastSettings()
	case http.MethodDelete:
		if err := s.settings.resetStations(); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		s.broadcastSettings()
	default:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	settings := s.loadSettings()
	// The window edits the list that plays, built-in or not.
	settings.Stations = settings.stations()
	writeJSON(w, settings)
}

// loadSettings reads the saved settings; one that can't be read is reported and the defaults
// stand in for it.
func (s *server) loadSettings() radioSettings {
	settings, err := s.settings.load()
	if err != nil {
		pluginkit.Info("radio: reading settings, playing the built-in stations: " + err.Error())
	}
	return settings
}

// playerSettings is what a radio page plays from: the carousel's stations and the stream
// volume, resolved from the saved settings. It's embedded in each page and sent in every
// `settings` message.
type playerSettings struct {
	Stations     []station `json:"stations"`
	StreamVolume int       `json:"streamVolume"`
}

func (s *server) player() playerSettings {
	settings := s.loadSettings()
	return playerSettings{Stations: resolveStations(settings.stations()), StreamVolume: settings.StreamVolume}
}

// settingsMessage is the tab message that pushes the player settings to a tab's page. Query
// holds the tab's args for the page to write into its own URL, so a reload keeps them; the
// page updates in place, so playback carries on.
type settingsMessage struct {
	Type string `json:"type"`
	playerSettings
	Query string `json:"query"`
}

func (s *server) sendSettings(tab string, args map[string]string, player playerSettings) {
	pluginkit.TabMessage(tab, settingsMessage{Type: "settings", playerSettings: player,
		Query: pluginkit.EncodeQuery(args)})
}

// broadcastSettings brings every open tab up to date with saved settings.
func (s *server) broadcastSettings() {
	player := s.player()
	for tab, args := range s.tabs.All() {
		s.sendSettings(tab, args, player)
	}
}

// setArgs applies a tab's changed args (the stdin `args` event).
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	s.sendSettings(tab, args, s.player())
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(v)
}

func serveFile(w http.ResponseWriter, r *http.Request, name string) {
	sub, _ := fs.Sub(webFS, "web")
	w.Header().Set("Cache-Control", "no-store")
	r2 := r.Clone(r.Context())
	r2.URL.Path = "/" + name
	http.FileServerFS(sub).ServeHTTP(w, r2)
}
