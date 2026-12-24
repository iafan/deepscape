package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sync"

	"github.com/iafan/deepscape-pluginkit"
)

// settings is what the app remembers for all drawings.
type settings struct {
	// Grid is the dot grid a tab opens with: "none", "small" or "large".
	Grid string `json:"grid"`
}

var grids = map[string]bool{"none": true, "small": true, "large": true}

type settingsStore struct {
	mu   sync.Mutex
	path string
}

func newSettingsStore(dir string) *settingsStore {
	return &settingsStore{path: filepath.Join(dir, "settings.json")}
}

// load returns the saved settings; a missing or unreadable value takes its
// default.
func (s *settingsStore) load() settings {
	s.mu.Lock()
	defer s.mu.Unlock()
	var saved settings
	if data, err := os.ReadFile(s.path); err == nil {
		json.Unmarshal(data, &saved)
	}
	if !grids[saved.Grid] {
		saved.Grid = "small"
	}
	return saved
}

func (s *settingsStore) save(changed settings) error {
	data, err := json.MarshalIndent(changed, "", "    ")
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return pluginkit.WriteFile(s.path, append(data, '\n'), 0o600)
}
