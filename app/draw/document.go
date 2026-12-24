package main

import (
	"encoding/json"
	"sync"
	"time"

	"github.com/iafan/deepscape-pluginkit"
)

// saveInterval is how long after a change the drawing's file is written, along
// with whatever changed in the meantime.
const saveInterval = 10 * time.Second

// document is an open tab's drawing. The page sends every change within a
// moment; the document puts it in the tab's draft at once and in its file, if
// it has one, at intervals, so a file under version control or watched by
// another program isn't rewritten at every stroke.
//
// It never writes over a version of the file that the page hasn't seen: it
// tells the page, which settles with the user which drawing to keep and answers
// with `update.Seen`.
type document struct {
	mu     sync.Mutex
	tab    string
	id     string
	drafts *draftStore
	draft  draft
	// revision is the page's number for the contents in draft.SVG, sent back
	// when they are saved.
	revision int
	timer    *time.Timer
	// quiet keeps messages from the page while they'd be about a file it has left.
	quiet bool
}

// contents is what a page starts from.
type contents struct {
	// File is the tab's file, empty for an untitled drawing.
	File string `json:"file"`
	SVG  string `json:"svg"`
	// Version is the file's version when SVG is what it holds; the page reports
	// it as seen once it has read the SVG.
	Version string `json:"version"`
	// Edited is whether the drawing has strokes its file lacks.
	Edited bool            `json:"edited"`
	View   json.RawMessage `json:"view"`
}

// update is a change the page reports. An absent field changes nothing.
type update struct {
	SVG      *string         `json:"svg"`
	Revision int             `json:"revision"`
	View     json.RawMessage `json:"view"`
	// Seen is a version of the file that the page has taken in, or that the user
	// chose to overwrite. Without SVG, the file holds the page's drawing.
	Seen *string `json:"seen"`
	// Save writes the file without waiting for the interval.
	Save bool `json:"save"`
}

// pageMessage is a tab message about the drawing's file:
//
//	saved       the file holds the page's contents of Revision
//	disk        the file has a version the page hasn't seen
//	saveFailed  the file couldn't be written, for the reason in Error
type pageMessage struct {
	Type     string `json:"type"`
	Revision int    `json:"revision,omitempty"`
	Error    string `json:"error,omitempty"`
}

// load returns what the page starts from: the draft's drawing if it has one,
// else the file's.
func (d *document) load() (contents, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	c := contents{File: d.draft.File, SVG: d.draft.SVG, View: d.draft.View}
	if d.draft.File == "" {
		return c, nil
	}
	if err := checkPath(d.draft.File); err != nil {
		return c, err
	}
	c.Edited = d.draft.SVG != ""
	if c.Edited {
		// The page sends them back at once, under a revision of its own.
		d.stopTimer()
		return c, nil
	}
	data, version, err := readVersion(d.draft.File)
	c.SVG, c.Version = string(data), version
	return c, err
}

func (d *document) apply(u update) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if u.View != nil {
		d.draft.View = u.View
	}
	if u.Seen != nil {
		d.draft.Base = *u.Seen
		d.draft.SVG = ""
	}
	if u.SVG != nil {
		d.draft.SVG = *u.SVG
		d.revision = u.Revision
	}
	if err := d.drafts.save(d.id, d.draft); err != nil {
		return err
	}
	if d.draft.File == "" || d.draft.SVG == "" {
		d.stopTimer()
	} else if u.Save {
		d.save()
	} else if d.timer == nil && u.SVG != nil {
		d.timer = time.AfterFunc(saveInterval, d.saveNow)
	}
	return nil
}

// moveTo writes the drawing to another file, which becomes the document's, and
// saves what the previous file lacks there. On an error the document stays with
// its file.
func (d *document) moveTo(path string, u update) error {
	if err := checkPath(path); err != nil {
		return err
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	// Whatever the file holds is replaced: the user agreed to it in the save dialog.
	data := []byte(*u.SVG)
	if err := pluginkit.WriteFile(path, data, 0o644); err != nil {
		return err
	}
	d.quiet = true
	d.save()
	d.quiet = false
	d.draft = draft{File: path, Base: versionOf(data), View: u.View}
	return d.drafts.save(d.id, d.draft)
}

func (d *document) saveNow() {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.save()
}

// close saves the drawing for the last time. What can't be saved stays in the
// draft, for the page that opens it next.
func (d *document) close() {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.quiet = true
	d.save()
}

func (d *document) stopTimer() {
	if d.timer != nil {
		d.timer.Stop()
		d.timer = nil
	}
}

// save writes what the file lacks, or tells the page why it can't; the draft
// keeps it then. The caller holds the lock.
func (d *document) save() {
	d.stopTimer()
	if d.draft.File == "" || d.draft.SVG == "" {
		return
	}
	if err := checkPath(d.draft.File); err != nil {
		d.tell(pageMessage{Type: "saveFailed", Error: err.Error()})
		return
	}
	data := []byte(d.draft.SVG)
	written := versionOf(data)
	_, onDisk, err := readVersion(d.draft.File)
	// A deleted file is written again.
	if err == nil && onDisk != "" && onDisk != d.draft.Base && onDisk != written {
		d.tell(pageMessage{Type: "disk"})
		return
	}
	if err == nil && onDisk != written {
		err = pluginkit.WriteFile(d.draft.File, data, 0o644)
	}
	if err != nil {
		d.tell(pageMessage{Type: "saveFailed", Error: err.Error()})
		return
	}
	d.draft.Base, d.draft.SVG = written, ""
	if err := d.drafts.save(d.id, d.draft); err != nil {
		pluginkit.Info("draft not updated: " + err.Error())
	}
	d.tell(pageMessage{Type: "saved", Revision: d.revision})
}

// fileChanged tells the page about a version of the file it hasn't seen. The
// document's own saves come here too, as the version it knows.
func (d *document) fileChanged() {
	d.mu.Lock()
	defer d.mu.Unlock()
	_, onDisk, err := readVersion(d.draft.File)
	if err == nil && onDisk != "" && onDisk != d.draft.Base {
		d.tell(pageMessage{Type: "disk"})
	}
}

// tell sends the page a message. One from a document being closed would reach
// the tab's next page.
func (d *document) tell(message pageMessage) {
	if !d.quiet {
		pluginkit.TabMessage(d.tab, message)
	}
}
