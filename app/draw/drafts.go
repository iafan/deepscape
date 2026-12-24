package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"

	"github.com/iafan/deepscape-pluginkit"
)

// draft is what the app keeps of a tab beyond its file: the view, and the
// drawing as long as no file has it. A page is discarded whenever its tab is
// suspended or reloaded, the app is rebuilt or Deepscape quits, and strokes not
// in a file would go with it.
type draft struct {
	// File is the tab's file; empty for an untitled drawing, which has only its draft.
	File string `json:"file,omitempty"`
	// Base is the version of the file (see readVersion) that the tab's drawing
	// grew from. A file with another version was changed by something else.
	Base string `json:"base,omitempty"`
	// SVG is the drawing, for a tab with a file only while the file lacks it.
	SVG string `json:"svg,omitempty"`
	// View is the page's view of the canvas, which only the page interprets.
	View json.RawMessage `json:"view,omitempty"`
}

// draftStore keeps drafts, each a file named after its id. They are never
// cleaned up: Deepscape reports a closed tab and a suspended one with the same
// event, so the app can't tell which drawings are done with.
type draftStore struct {
	dir string
}

// draftID matches the ids newDraftID makes. A tab's id comes from its args,
// which a hand-edited config or a link can set, so it is checked before it
// becomes part of a path.
var draftID = regexp.MustCompile(`^[0-9a-f]{16}$`)

func newDraftID() string {
	b := make([]byte, 8)
	rand.Read(b)
	return hex.EncodeToString(b)
}

func (d *draftStore) path(id string) string {
	return filepath.Join(d.dir, id+".json")
}

// load returns a draft, empty when there is none.
func (d *draftStore) load(id string) (draft, error) {
	var loaded draft
	data, err := os.ReadFile(d.path(id))
	if errors.Is(err, fs.ErrNotExist) {
		return loaded, nil
	}
	if err != nil {
		return loaded, err
	}
	err = json.Unmarshal(data, &loaded)
	return loaded, err
}

// save replaces a draft. An untitled drawing with nothing in it has none.
func (d *draftStore) save(id string, changed draft) error {
	if changed.File == "" && changed.SVG == "" {
		if err := os.Remove(d.path(id)); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
		return nil
	}
	data, err := json.Marshal(changed)
	if err != nil {
		return err
	}
	return pluginkit.WriteFile(d.path(id), data, 0o600)
}
