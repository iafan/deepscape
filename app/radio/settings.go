package main

import (
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"sync"
)

// radioSettings is what the Settings window edits, saved as settings.json beside the
// binary, so every tab of the app shares it.
type radioSettings struct {
	// Stations are the user's list; nil, saved as null, stands for the built-in list, so it
	// tracks the app's own list rather than a copy of it.
	Stations []stationEntry `json:"stations"`
	// StreamVolume is the volume direct audio streams play at, 0–100. A YouTube station
	// plays at the volume its own player keeps.
	StreamVolume int `json:"streamVolume"`
}

// defaultStreamVolume is the stream volume until the user sets one.
const defaultStreamVolume = 100

// normalize keeps values in range.
func (s *radioSettings) normalize() {
	s.StreamVolume = min(max(s.StreamVolume, 0), 100)
}

// stations is the list that plays: the user's, or the built-in one.
func (s radioSettings) stations() []stationEntry {
	if s.Stations == nil {
		return defaultStations
	}
	return s.Stations
}

// settingsStore reads and writes settings.json. The file holds only what the user saved:
// with none, the built-in stations play at the default volume.
type settingsStore struct {
	mu   sync.Mutex
	path string
}

func newSettingsStore() *settingsStore {
	dir := "."
	if exe, err := os.Executable(); err == nil {
		dir = filepath.Dir(exe)
	}
	return &settingsStore{path: filepath.Join(dir, "settings.json")}
}

// load returns the saved settings, or the defaults when none are saved. A file that can't
// be read or parsed is reported, and the defaults stand in so the radio still plays.
func (s *settingsStore) load() (radioSettings, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	defaults := radioSettings{StreamVolume: defaultStreamVolume}
	data, err := os.ReadFile(s.path)
	if errors.Is(err, fs.ErrNotExist) {
		return defaults, nil
	}
	if err != nil {
		return defaults, err
	}
	// Unmarshaled over the defaults, so a file from before a setting existed keeps its default.
	saved := radioSettings{StreamVolume: defaultStreamVolume}
	if err := json.Unmarshal(data, &saved); err != nil {
		return defaults, err
	}
	saved.normalize()
	return saved, nil
}

// save writes the settings through a temporary file, so a crash mid-write can't leave
// settings.json half written.
func (s *settingsStore) save(settings radioSettings) error {
	data, err := json.MarshalIndent(settings, "", "    ")
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, append(data, '\n'), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

// resetStations brings back the built-in stations, keeping the other settings. With nothing
// else changed from its default, the file goes.
func (s *settingsStore) resetStations() error {
	settings, _ := s.load()
	settings.Stations = nil
	if settings.StreamVolume != defaultStreamVolume {
		return s.save(settings)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := os.Remove(s.path); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return nil
}
