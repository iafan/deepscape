package main

import (
	"path/filepath"
	"slices"
	"strconv"
	"sync"
	"time"

	"github.com/iafan/deepscape-pluginkit"
)

// staleAfter drops a tenant that hasn't reported for this long: a tab closed
// without its program reporting `clear` would otherwise keep its floor forever.
const staleAfter = 24 * time.Hour

// tenant is one floor of the tower: the latest program status reported from a
// Deepscape tab. A tab's terminals share the floor, the latest report winning.
type tenant struct {
	// Key is the source tab, or the surface for an event attributed to none.
	Key string `json:"key"`
	// State is the program status protocol's state: idle, working, done,
	// blocked or error (`clear` moves the tenant out instead).
	State string `json:"state"`
	// Kind says what a blocked program waits for: permission, question, auth.
	Kind string `json:"kind,omitempty"`
	// Folder is the last part of the terminal's working directory, which
	// names the floor: it says which project the program works on.
	Folder  string `json:"folder,omitempty"`
	App     string `json:"app,omitempty"`
	Title   string `json:"title,omitempty"`
	Message string `json:"message,omitempty"`
	// Progress is 0–100, or -1 when the report gave none.
	Progress int `json:"progress"`
	// Since is when State (and Kind) took their values; reports that repeat
	// them leave it alone, so the page can tell how long the tenant has been
	// at it.
	Since   time.Time `json:"since"`
	Updated time.Time `json:"updated"`
	Arrived time.Time `json:"arrived"`
	// Done and Errors count the reports that entered those states, which the
	// page shows as trophies and crumpled paper.
	Done   int `json:"done"`
	Errors int `json:"errors"`
}

// tower holds the tenants since the app started, in order of arrival — the
// floors bottom up. Deepscape runs the app only while one of its tabs (or
// wallpapers) is open, so the tower starts empty each time it runs.
type tower struct {
	mu      sync.Mutex
	tenants []*tenant
}

func newTower() *tower { return &tower{} }

// apply records a `programStatus` event; false when it changed nothing worth
// telling the pages.
func (t *tower) apply(ev pluginkit.HostEvent) bool {
	key := ev.SourceTab
	if key == "" {
		key = ev.Payload["surfaceID"]
	}
	if key == "" {
		return false
	}
	at := ev.Time
	if at.IsZero() {
		at = time.Now()
	}

	t.mu.Lock()
	defer t.mu.Unlock()
	t.prune(at)
	i := slices.IndexFunc(t.tenants, func(tn *tenant) bool { return tn.Key == key })
	state := ev.Payload["state"]
	if state == "clear" {
		if i < 0 {
			return false
		}
		t.tenants = slices.Delete(t.tenants, i, i+1)
		return true
	}
	if i < 0 {
		t.tenants = append(t.tenants, &tenant{Key: key, Arrived: at})
		i = len(t.tenants) - 1
	}
	tn := t.tenants[i]
	kind := ev.Payload["kind"]
	if tn.State != state || tn.Kind != kind {
		tn.Since = at
		switch state {
		case "done":
			tn.Done++
		case "error":
			tn.Errors++
		}
	}
	tn.State, tn.Kind, tn.Message = state, kind, ev.Payload["message"]
	// A report replaces the program's record completely, but the floor keeps
	// its name across reports that leave it out, so its sign doesn't flicker.
	if app := ev.Payload["app"]; app != "" {
		tn.App = app
	}
	if title := ev.Payload["title"]; title != "" {
		tn.Title = title
	}
	if pwd := ev.Payload["pwd"]; pwd != "" {
		tn.Folder = filepath.Base(pwd)
	}
	tn.Progress = -1
	if p, err := strconv.Atoi(ev.Payload["progress"]); err == nil {
		tn.Progress = p
	}
	tn.Updated = at
	return true
}

// snapshot returns copies of the current tenants, bottom floor first.
func (t *tower) snapshot() []tenant {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.prune(time.Now())
	list := make([]tenant, len(t.tenants))
	for i, tn := range t.tenants {
		list[i] = *tn
	}
	return list
}

func (t *tower) prune(now time.Time) {
	t.tenants = slices.DeleteFunc(t.tenants, func(tn *tenant) bool {
		return now.Sub(tn.Updated) > staleAfter
	})
}

// tenantsMessage is the tab message that pushes the whole tower to a page.
type tenantsMessage struct {
	Type    string   `json:"type"`
	Tenants []tenant `json:"tenants"`
}

// record applies a host event (the stdin `host` event) and pushes the tower to
// every open page.
func (s *server) record(ev pluginkit.HostEvent) {
	if ev.Type != "programStatus" || !s.tower.apply(ev) {
		return
	}
	msg := tenantsMessage{Type: "tenants", Tenants: s.tower.snapshot()}
	for tab := range s.tabs.All() {
		pluginkit.TabMessage(tab, msg)
	}
}
