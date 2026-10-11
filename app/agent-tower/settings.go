package main

import "github.com/iafan/deepscape-pluginkit"

// settings is a tab's args resolved for its page. It is sent embedded in each
// page and in every `settings` message.
type settings struct {
	// Lighting picks what sets day and night: "clock" (the local time of
	// day), "theme" (the window's light or dark appearance), "day" or "night".
	Lighting string `json:"lighting"`
	// Demo adds make-believe tenants beside the real ones.
	Demo bool `json:"demo"`
}

// settingsMessage is the tab message that pushes a tab's settings to its page.
// Query holds the new args for the page to write into its own URL (Deepscape
// leaves it alone), so a reload keeps them.
type settingsMessage struct {
	Type     string   `json:"type"`
	Settings settings `json:"settings"`
	Query    string   `json:"query"`
}

// resolve turns a tab's args into settings; an unrecognized value falls back
// to the default rather than failing the page.
func resolve(args map[string]string) settings {
	st := settings{Lighting: "clock", Demo: args["demo"] == "true"}
	switch args["lighting"] {
	case "theme", "day", "night":
		st.Lighting = args["lighting"]
	}
	return st
}

// setArgs applies a tab's changed args (the stdin `args` event) and pushes the
// new settings to the page, which applies them in place.
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	pluginkit.TabMessage(tab, settingsMessage{Type: "settings", Settings: resolve(args), Query: pluginkit.EncodeQuery(args)})
}
