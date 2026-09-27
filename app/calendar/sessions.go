package main

import (
	"net/url"
	"sync"
)

// calendarState is a session's settings resolved for its page. It is sent
// embedded in each page and in every `state` message.
type calendarState struct {
	// WeekStart is the first column of the month grid: "monday" or "sunday".
	WeekStart string `json:"weekStart"`
}

// stateMessage is the tab message that pushes a session's state to its page.
// Query holds the new args for the page to write into its own URL (Deepscape
// leaves it alone), so a reload keeps them.
type stateMessage struct {
	Type  string        `json:"type"`
	State calendarState `json:"state"`
	Query string        `json:"query"`
}

// sessionStore tracks each surface's settings (its tab args), keyed by the
// surface UUID Deepscape puts in the page URL. The args are the source of
// truth — Deepscape persists them with the tab — so a session is rebuilt from
// the URL on every page load, and the app stores nothing itself.
type sessionStore struct {
	mu       sync.Mutex
	sessions map[string]map[string]string
}

func newSessionStore() *sessionStore {
	return &sessionStore{sessions: map[string]map[string]string{}}
}

// open records a session from the args of a page it loaded, and returns its
// resolved state for the page to start from.
func (s *sessionStore) open(uuid string, args map[string]string) calendarState {
	s.mu.Lock()
	s.sessions[uuid] = args
	s.mu.Unlock()
	return resolve(args)
}

// setArgs applies the tab's changed args (the stdin `args` event) and pushes
// the new state to the page.
func (s *sessionStore) setArgs(uuid string, args map[string]string) {
	s.mu.Lock()
	s.sessions[uuid] = args
	s.mu.Unlock()
	q := url.Values{}
	for k, v := range args {
		q.Set(k, v)
	}
	emitTabMessage(uuid, stateMessage{Type: "state", State: resolve(args), Query: q.Encode()})
}

func (s *sessionStore) remove(uuid string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.sessions, uuid)
	if len(s.sessions) == 0 {
		emitStatus("idle")
	}
}

// resolve turns a session's args into what to show; an unrecognized value falls
// back to the default rather than failing the page.
func resolve(args map[string]string) calendarState {
	st := calendarState{WeekStart: "monday"}
	if args["weekStart"] == "sunday" {
		st.WeekStart = "sunday"
	}
	return st
}
