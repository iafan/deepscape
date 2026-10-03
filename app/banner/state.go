package main

import (
	"math"
	"strconv"

	"github.com/iafan/deepscape-pluginkit"
)

// defaultSize is the font size, in CSS pixels, of a tab whose `size` is
// missing or not a positive number.
const defaultSize = 48

// bannerState is a tab's settings resolved for its page. It is sent embedded
// in each page and in every `state` message.
type bannerState struct {
	// Background ("#rrggbb", an `rgbColor` property) and Color ("#rrggbbaa", an
	// `rgbaColor` property) pass through as stored; the page falls back to the
	// theme's colors for an empty or invalid one.
	Background string `json:"background"`
	Color      string `json:"color"`
	// Font is a theme font role (a `font` property): "accent", "regular"
	// or "mono".
	Font string  `json:"font"`
	Size float64 `json:"size"`
	Text string  `json:"text"`
	// XOffset and YOffset shift the text from the bottom-left corner, in CSS
	// pixels: right and up for positive values, left and down for negative.
	XOffset float64 `json:"xOffset"`
	YOffset float64 `json:"yOffset"`
}

// stateMessage is the tab message that pushes a tab's state to its page.
// Query holds the new args for the page to write into its own URL (Deepscape
// leaves it alone), so a reload keeps them.
type stateMessage struct {
	Type  string      `json:"type"`
	State bannerState `json:"state"`
	Query string      `json:"query"`
}

// themeFonts are the font roles a `font` property stores (Deepscape's
// `AppProperty.themeFonts`), each a family deepscape://theme.css defines as
// --deepscape-font-<role>.
var themeFonts = map[string]bool{"accent": true, "regular": true, "mono": true}

// resolve turns a tab's args into what to show; an unrecognized value falls
// back to the default rather than failing the page.
func resolve(args map[string]string) bannerState {
	size, err := strconv.ParseFloat(args["size"], 64)
	if err != nil || !(size > 0) {
		size = defaultSize
	}
	font := args["font"]
	if !themeFonts[font] {
		font = "regular"
	}
	return bannerState{
		Background: args["background"],
		Color:      args["color"],
		Font:       font,
		Size:       size,
		Text:       args["text"],
		XOffset:    offset(args["xOffset"]),
		YOffset:    offset(args["yOffset"]),
	}
}

// offset parses an offset arg; anything but a finite number is no shift.
func offset(arg string) float64 {
	v, err := strconv.ParseFloat(arg, 64)
	if err != nil || math.IsInf(v, 0) || math.IsNaN(v) {
		return 0
	}
	return v
}

// setArgs applies a tab's changed args (the stdin `args` event) and pushes the
// new state to the page, which re-renders in place.
func (s *server) setArgs(tab string, args map[string]string) {
	s.tabs.Set(tab, args)
	pluginkit.TabMessage(tab, stateMessage{Type: "state", State: resolve(args), Query: pluginkit.EncodeQuery(args)})
}
