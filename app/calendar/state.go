package main

import "github.com/iafan/deepscape-pluginkit"

// calendarState is a tab's settings resolved for its page. It is sent embedded
// in each page and in every `state` message.
type calendarState struct {
	// WeekStart is the first column of the month grid: "monday" or "sunday".
	WeekStart string `json:"weekStart"`
}

// stateMessage is the tab message that pushes a tab's state to its page.
// Query holds the new args for the page to write into its own URL (Deepscape
// leaves it alone), so a reload keeps them.
type stateMessage struct {
	Type  string        `json:"type"`
	State calendarState `json:"state"`
	Query string        `json:"query"`
}

// resolve turns a tab's args into what to show; an unrecognized value falls
// back to the default rather than failing the page.
func resolve(args map[string]string) calendarState {
	st := calendarState{WeekStart: "monday"}
	if args["weekStart"] == "sunday" {
		st.WeekStart = "sunday"
	}
	return st
}

// setArgs applies a tab's changed args (the stdin `args` event) and pushes the
// new state to the page, which re-renders in place.
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	pluginkit.TabMessage(tab, stateMessage{Type: "state", State: resolve(args), Query: pluginkit.EncodeQuery(args)})
}
