package main

import (
	"fmt"
	"net/url"
	"sort"
	"strings"
	"sync"
)

// wallpaperState is a session's settings resolved against the installed packs:
// what its wallpaper pages should show. It is sent embedded in each page and
// in every `state` message.
type wallpaperState struct {
	Pack      string `json:"pack"`
	Wallpaper string `json:"wallpaper"`
	// Packs lists every installed pack with its wallpapers, for the preview
	// controls' pickers.
	Packs []packChoice `json:"packs"`
	// Time is the fixed time of day as "HH:MM"; nil follows the wall clock.
	Time *string `json:"time"`
	// Error explains why nothing can be shown (no packs installed); the rest
	// of the state is then empty.
	Error string `json:"error,omitempty"`
}

// packChoice is one installed pack as the preview controls offer it.
type packChoice struct {
	ID         string      `json:"id"`
	Name       string      `json:"name"`
	Wallpapers []wallpaper `json:"wallpapers"`
}

// stateMessage is the tab message that pushes a session's state to its pages.
// Type "state" means the tab's settings changed, so pages show them, and Query
// holds the new args for the page to write into its own URL (Deepscape leaves
// it alone), so a reload keeps them. "packs" means the installed packs changed,
// and Changed lists the packs whose files did, so a page reloads the one it
// shows only when that pack is among them.
type stateMessage struct {
	Type    string         `json:"type"`
	State   wallpaperState `json:"state"`
	Query   string         `json:"query,omitempty"`
	Changed []string       `json:"changed,omitempty"`
}

// sessionStore tracks each surface's settings (its tab args), keyed by the
// surface UUID Deepscape puts in the page URL. The args are the source of
// truth — Deepscape persists them with the tab — so a session is rebuilt from
// the URL on every page load, and the app stores nothing itself.
type sessionStore struct {
	packs *packRegistry

	mu       sync.Mutex
	sessions map[string]map[string]string
}

func newSessionStore(packs *packRegistry) *sessionStore {
	return &sessionStore{packs: packs, sessions: map[string]map[string]string{}}
}

// open records a session from the args of a page it loaded, and returns its
// resolved state for the page to start from.
func (s *sessionStore) open(uuid string, args map[string]string) wallpaperState {
	s.mu.Lock()
	s.sessions[uuid] = args
	s.mu.Unlock()
	return s.resolve(args)
}

// setArgs applies the tab's changed args (the stdin `args` event) and pushes
// the new state, so the session's pages ease to it without reloading.
func (s *sessionStore) setArgs(uuid string, args map[string]string) {
	s.mu.Lock()
	s.sessions[uuid] = args
	s.mu.Unlock()
	emitTabMessage(uuid, stateMessage{Type: "state", State: s.resolve(args), Query: encodeQuery(args)})
}

// save asks Deepscape to persist `changes` merged over the session's args, keeping
// the args it doesn't touch (a `time` kept while following the clock). The
// session itself changes only when Deepscape echoes the saved args back
// (`setArgs`), so the page never shows settings as saved that weren't. False
// when the session is unknown.
func (s *sessionStore) save(uuid string, changes map[string]string) bool {
	s.mu.Lock()
	current, ok := s.sessions[uuid]
	merged := make(map[string]string, len(current)+len(changes))
	for k, v := range current {
		merged[k] = v
	}
	s.mu.Unlock()
	if !ok {
		return false
	}
	for k, v := range changes {
		merged[k] = v
	}
	emitSaveArgs(uuid, merged)
	return true
}

func (s *sessionStore) remove(uuid string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.sessions, uuid)
	if len(s.sessions) == 0 {
		emitStatus("idle")
	}
}

// packsChanged re-resolves every session after a pack rescan (a session whose
// pack disappeared falls back to another) and tells its pages which packs'
// files changed.
func (s *sessionStore) packsChanged(changed map[string]bool) {
	s.mu.Lock()
	snapshot := make(map[string]map[string]string, len(s.sessions))
	for uuid, args := range s.sessions {
		snapshot[uuid] = args
	}
	s.mu.Unlock()
	ids := make([]string, 0, len(changed))
	for id := range changed {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for uuid, args := range snapshot {
		emitTabMessage(uuid, stateMessage{Type: "packs", State: s.resolve(args), Changed: ids})
	}
}

// encodeQuery spells args as a URL query (without the "?").
func encodeQuery(args map[string]string) string {
	q := url.Values{}
	for k, v := range args {
		q.Set(k, v)
	}
	return q.Encode()
}

// resolve turns a session's args into what to show: the requested pack and
// wallpaper when installed, else the first available, so a stale or missing
// setting still shows something.
func (s *sessionStore) resolve(args map[string]string) wallpaperState {
	p := s.packFor(args["pack"])
	if p == nil {
		return wallpaperState{Error: "No wallpaper packs are installed in ~/.deepscape/live-wallpapers"}
	}
	st := wallpaperState{Pack: p.ID, Packs: s.packChoices()}
	// `auto` defaults to on, so a session without it follows the clock; only an
	// explicit "false" shows the fixed `time`.
	if args["auto"] == "false" {
		st.Time = parseTime(args["time"])
	}
	if p.hasWallpaper(args["wallpaper"]) {
		st.Wallpaper = args["wallpaper"]
	} else if len(p.Wallpapers) > 0 {
		st.Wallpaper = p.Wallpapers[0].ID
	}
	return st
}

// packChoices lists the installed packs for the preview controls. Empty lists
// encode as [] rather than null, so the page never has to guard them.
func (s *sessionStore) packChoices() []packChoice {
	choices := []packChoice{}
	for _, p := range s.packs.list() {
		wps := p.Wallpapers
		if wps == nil {
			wps = []wallpaper{}
		}
		choices = append(choices, packChoice{ID: p.ID, Name: p.Name, Wallpapers: wps})
	}
	return choices
}

// packFor returns the pack `id` when installed, else the first pack.
func (s *sessionStore) packFor(id string) *pack {
	if p := s.packs.get(id); p != nil {
		return p
	}
	if all := s.packs.list(); len(all) > 0 {
		return all[0]
	}
	return nil
}

// parseTime reads a `time` arg as "HH:MM" (normalized to two-digit fields); an
// unreadable value is nil, which follows the clock.
func parseTime(v string) *string {
	var h, m int
	if n, err := fmt.Sscanf(strings.TrimSpace(v), "%d:%d", &h, &m); err != nil || n != 2 ||
		h < 0 || h > 23 || m < 0 || m > 59 {
		return nil
	}
	t := fmt.Sprintf("%02d:%02d", h, m)
	return &t
}
