package main

import (
	"net/url"
	"strings"
)

// stationEntry is a station as the settings store and edit it: the name and URL the user
// typed, kept as typed so an entry still being written isn't lost.
type stationEntry struct {
	Name string `json:"name"`
	URL  string `json:"url"`
}

// station is one card in the carousel, resolved from an entry. Kind is "youtube" for a
// page the owned pane plays, or "stream" for audio the page's own <audio> plays.
type station struct {
	Name string `json:"name"`
	URL  string `json:"url"`
	Kind string `json:"kind"`
}

// defaultStations play until the user saves stations of their own.
var defaultStations = []stationEntry{
	{"Lofi Girl / lofi hip hop radio", "https://www.youtube.com/watch?v=rFZHOHl-L8A"},
	{"Lofi Girl / synthwave radio", "https://www.youtube.com/watch?v=4xDzrJKXOOY"},
	{"Devs FM / Terminal 1987 Never Closed", "https://www.youtube.com/watch?v=gopYmb38DgM"},
	{"RetroPulse FM / 80s Retro Synthwave & Chillwave Radio", "https://www.youtube.com/watch?v=jY3A06qWwfw"},
	{"Versus Music Official / ARC Raiders Soundtrack", "https://www.youtube.com/watch?v=TgoAXlFRDRU"},
	{"Cassiopeia Station", "https://stream.cassiopeia-station.ru:5015/stream"},
	{"SpaceWave - Cosmic Relaxation / Blade Runner Bliss: PURE Ambient Cyberpunk Music", "https://www.youtube.com/watch?v=4FhsjQ2xess"},
	{"Alex Kroune / Chromanova.fm", "https://music.youtube.com/watch?v=Pu0FUlen0RE&list=PLlirO9OeWNoT_FYPzeLX5149M2kapWc8R"},
	{"Moebius FM / 2096 Escape the Drones", "https://www.youtube.com/watch?v=6xLxC7a1_fU"},
	{"Moebius FM / 1994 Outrun the Past", "https://www.youtube.com/watch?v=1DMTQnG-7cs"},
	{"Deep Citadel / Deep Work Music", "https://www.youtube.com/watch?v=yeb-IGR4G5M"},
}

// resolveStations turns entries into the carousel's stations, in order, leaving out any
// whose URL isn't an http(s) URL.
func resolveStations(entries []stationEntry) []station {
	stations := []station{}
	for _, entry := range entries {
		if s, ok := resolveStation(entry); ok {
			stations = append(stations, s)
		}
	}
	return stations
}

func resolveStation(entry stationEntry) (station, bool) {
	u, kind, ok := canonicalURL(entry.URL)
	if !ok {
		return station{}, false
	}
	name := strings.TrimSpace(entry.Name)
	if name == "" {
		name = u.Host
	}
	return station{Name: name, URL: u.String(), Kind: kind}, true
}

// canonicalURL parses a station URL and trims a YouTube one to what picks its video: false
// for anything but an http(s) URL. Kind is "youtube" or "stream" (see `station`).
func canonicalURL(raw string) (u *url.URL, kind string, ok bool) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, "", false
	}
	if yt := youTubeURL(u); yt != nil {
		return yt, "youtube", true
	}
	return u, "stream", true
}

// youTubeURL is the minimal URL of the video a YouTube link plays, or nil for a link to
// anything else. Every form of a video link — a short youtu.be link, /live/ and /shorts/
// paths, a watch page reached from a playlist with its index, timestamp and tracking
// parameters — becomes https://www.youtube.com/watch?v=ID, which also keeps the pane on the
// host the content script matches from its first load. On YouTube Music the playlist is the
// station, so a music link keeps its `list`.
func youTubeURL(u *url.URL) *url.URL {
	host := strings.ToLower(u.Hostname())
	// `list`, when given, follows `v`, as in the links YouTube itself writes.
	watch := func(host, id, list string) *url.URL {
		query := "v=" + url.QueryEscape(id)
		if list != "" {
			query += "&list=" + url.QueryEscape(list)
		}
		return &url.URL{Scheme: "https", Host: host, Path: "/watch", RawQuery: query}
	}
	if host == "youtu.be" {
		if id := strings.Trim(u.Path, "/"); id != "" {
			return watch("www.youtube.com", id, "")
		}
		return nil
	}
	if !isYouTubeHost(host) {
		return nil
	}
	if host == "music.youtube.com" {
		if id := u.Query().Get("v"); id != "" {
			return watch(host, id, u.Query().Get("list"))
		}
		return u
	}
	if id := u.Query().Get("v"); u.Path == "/watch" && id != "" {
		return watch("www.youtube.com", id, "")
	}
	for _, prefix := range []string{"/live/", "/shorts/"} {
		if id := strings.TrimPrefix(u.Path, prefix); id != u.Path && id != "" {
			return watch("www.youtube.com", strings.Trim(id, "/"), "")
		}
	}
	return u
}

func isYouTubeHost(host string) bool {
	host = strings.ToLower(host)
	return host == "youtube.com" || strings.HasSuffix(host, ".youtube.com")
}
