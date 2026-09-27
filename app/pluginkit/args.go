package pluginkit

import (
	"maps"
	"sync"
)

// ArgsStore holds the args of each open tab, keyed by tab UUID. The args are
// an app's only per-tab state: Deepscape persists them with the tab and puts
// them in the page URL, so whatever an app shows is derived from them, and a
// page load restores them.
//
// An app whose page reloads on changed args (`ArgsChanged`) sets them from the
// page load, not the stdin `args` event, since the page may still act on the
// old args before it reloads (notes saves unsaved edits to the file being
// left). An app whose page updates in place sets them from the event as well.
//
// Stored and returned args are shared and must be treated as read-only.
type ArgsStore struct {
	// changeMu serializes changes, so onChange sees them in the order they
	// were made, and never a stale set after a newer one.
	changeMu sync.Mutex
	mu       sync.Mutex
	tabs     map[string]map[string]string
	onChange func(all map[string]map[string]string)
}

// NewArgsStore returns an empty store. `onChange`, when not nil, runs after
// each change with every open tab's args, for the app to bring what it keeps
// alongside (such as file watchers) in line with the open tabs. It may read
// the store but not change it.
func NewArgsStore(onChange func(all map[string]map[string]string)) *ArgsStore {
	return &ArgsStore{tabs: map[string]map[string]string{}, onChange: onChange}
}

// Set records a tab's args, opening the tab if it is new.
func (s *ArgsStore) Set(tab string, args map[string]string) {
	s.change(func() bool {
		if current, ok := s.tabs[tab]; ok && maps.Equal(current, args) {
			return false
		}
		s.tabs[tab] = maps.Clone(args)
		return true
	})
}

// Remove closes a tab, and reports "idle" once no tab is left, which lets
// Deepscape stop the app.
func (s *ArgsStore) Remove(tab string) {
	s.change(func() bool {
		_, ok := s.tabs[tab]
		delete(s.tabs, tab)
		if len(s.tabs) == 0 {
			Status("idle")
		}
		return ok
	})
}

// Args returns a tab's args; false when the tab isn't open.
func (s *ArgsStore) Args(tab string) (map[string]string, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	args, ok := s.tabs[tab]
	return args, ok
}

// All returns every open tab's args, keyed by tab.
func (s *ArgsStore) All() map[string]map[string]string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return maps.Clone(s.tabs)
}

// Save asks Deepscape to save `changes` merged over the tab's args, keeping
// the args it doesn't touch. The store changes only when Deepscape confirms
// with the stdin `args` event (see `SaveArgs`). False when the tab isn't open.
func (s *ArgsStore) Save(tab string, changes map[string]string) bool {
	current, ok := s.Args(tab)
	if !ok {
		return false
	}
	merged := make(map[string]string, len(current)+len(changes))
	maps.Copy(merged, current)
	maps.Copy(merged, changes)
	SaveArgs(tab, merged)
	return true
}

// change applies `apply` (true when it changed anything) under the lock, then
// runs onChange outside it, so onChange can read the store.
func (s *ArgsStore) change(apply func() bool) {
	s.changeMu.Lock()
	defer s.changeMu.Unlock()
	s.mu.Lock()
	changed := apply()
	all := maps.Clone(s.tabs)
	s.mu.Unlock()
	if changed && s.onChange != nil {
		s.onChange(all)
	}
}
