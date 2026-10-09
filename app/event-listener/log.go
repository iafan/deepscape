package main

import (
	"sync"

	"github.com/iafan/deepscape-pluginkit"
)

// maxEvents bounds the log; the oldest events drop off first.
const maxEvents = 500

// loggedEvent is a host event as a page shows it. Seq numbers events in the
// order they arrived, so a page that gets an event both embedded at load and
// as a message shows it once.
type loggedEvent struct {
	Seq int64 `json:"seq"`
	pluginkit.HostEvent
}

// eventMessage is the tab message that pushes one new event to a page.
type eventMessage struct {
	Type  string      `json:"type"`
	Event loggedEvent `json:"event"`
}

// eventLog holds the events received since the app started. Deepscape runs
// the app only while one of its tabs is open, so the log starts with the
// first tab and ends with the last.
type eventLog struct {
	mu     sync.Mutex
	seq    int64
	events []loggedEvent
}

func (l *eventLog) add(ev pluginkit.HostEvent) loggedEvent {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.seq++
	logged := loggedEvent{Seq: l.seq, HostEvent: ev}
	l.events = append(l.events, logged)
	if len(l.events) > maxEvents {
		l.events = l.events[len(l.events)-maxEvents:]
	}
	return logged
}

func (l *eventLog) snapshot() []loggedEvent {
	l.mu.Lock()
	defer l.mu.Unlock()
	return append([]loggedEvent{}, l.events...)
}

// record logs a host event (the stdin `host` event) and pushes it to every
// open tab.
func (s *server) record(ev pluginkit.HostEvent) {
	logged := s.log.add(ev)
	for tab := range s.tabs.All() {
		pluginkit.TabMessage(tab, eventMessage{Type: "event", Event: logged})
	}
}
