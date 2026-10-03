package main

import (
	"encoding/json"
	"fmt"
)

// web/settings.json is the Settings window's schema: the window lays itself out from it
// (deepscape://ui/settings.js, see docs/webapi/ui-components.md), and the app takes each
// numeric setting's default and range from it, so the two can't disagree.

// schemaSetting is the part of a schema entry the app reads.
type schemaSetting struct {
	Key     string `json:"key"`
	Default *int   `json:"default"`
	Min     *int   `json:"min"`
	Max     *int   `json:"max"`
}

// intSetting is a numeric setting's default and range, from the schema.
type intSetting struct {
	Default, Min, Max int
}

// clamp keeps v within the setting's range.
func (s intSetting) clamp(v int) int {
	return min(max(v, s.Min), s.Max)
}

// streamVolume is the volume direct audio streams play at until the user sets one, and the
// range it's kept in.
var streamVolume = mustIntSetting("streamVolume")

// mustIntSetting reads `key`'s default and range from the embedded schema. The schema ships
// inside the binary, so one that doesn't parse or lacks them is a build mistake, reported
// at startup.
func mustIntSetting(key string) intSetting {
	data, err := webFS.ReadFile("web/settings.json")
	if err != nil {
		panic(err)
	}
	var sections []struct {
		Settings []schemaSetting `json:"settings"`
	}
	if err := json.Unmarshal(data, &sections); err != nil {
		panic(fmt.Sprintf("web/settings.json: %v", err))
	}
	for _, section := range sections {
		for _, s := range section.Settings {
			if s.Key != key {
				continue
			}
			if s.Default == nil || s.Min == nil || s.Max == nil {
				panic(fmt.Sprintf("web/settings.json: %q needs a default, min and max", key))
			}
			return intSetting{Default: *s.Default, Min: *s.Min, Max: *s.Max}
		}
	}
	panic(fmt.Sprintf("web/settings.json: no %q setting", key))
}
