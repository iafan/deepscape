package document

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/iafan/deepscape-pluginkit"
)

// saveInterval is how long after a change the file is written, along with
// whatever changed in the meantime: often enough to lose little in a crash, and
// seldom enough to spare the disk, and whatever watches the file, a write for
// every keystroke.
const saveInterval = 10 * time.Second

// document is an open tab's document. What the page has changed is held in
// memory until it is saved.
//
// It never writes over a version of the file that the page hasn't seen: it
// tells the page, which settles with the user which one to keep and answers with
// `update.Seen`.
type document struct {
	store *Store
	tab   string
	// recovered is the draft with changes that the tab's previous page made and
	// its file couldn't take.
	recovered string

	mu   sync.Mutex
	file string
	// base is the version of the file (see readVersion) that the page's text grew
	// from. A file with another version was changed by something else.
	base string
	// unsaved is the text the file lacks, nil when it has everything, and revision
	// the page's number for it.
	unsaved  *string
	revision int
	timer    *time.Timer
	// quiet keeps messages from the page while they'd be about a file it has left.
	quiet bool
}

// contents is what a page starts from, and what it reads when the file changes.
type contents struct {
	File string `json:"file"`
	// Draft is whether the user has yet to choose a file for the document.
	Draft bool   `json:"draft"`
	Text  string `json:"text"`
	// Version is the version of the file with this text; the page reports it as
	// seen once it has read it. Empty when the file doesn't exist.
	Version string `json:"version"`
	// Recovered is the file that kept changes the tab's previous page couldn't save.
	Recovered string `json:"recovered,omitempty"`
}

// update is a change the page reports. An absent field changes nothing.
type update struct {
	Text     *string `json:"text"`
	Revision int     `json:"revision"`
	// Seen is a version of the file that the page has taken in, or that the user
	// chose to overwrite. Without Text, the file holds what the page has.
	Seen *string `json:"seen"`
	// Save writes the file without waiting for the interval.
	Save bool `json:"save"`
}

// pageMessage is a tab message about the document's file:
//
//	saved        the file holds the page's text of Revision
//	fileChanged  the file has a version the page hasn't seen
//	saveFailed   the file couldn't be written, for the reason in Error
type pageMessage struct {
	Type     string `json:"type"`
	Revision int    `json:"revision,omitempty"`
	Error    string `json:"error,omitempty"`
}

func (d *document) load() (contents, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	data, version, err := readVersion(d.file)
	return contents{File: d.file, Draft: d.store.isDraft(d.file), Text: string(data), Version: version,
		Recovered: d.recovered}, err
}

func (d *document) apply(u update) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if u.Seen != nil {
		d.base = *u.Seen
		d.unsaved = nil
	}
	if u.Text != nil {
		d.unsaved = u.Text
		d.revision = u.Revision
	}
	switch {
	case d.unsaved == nil:
		d.stopTimer()
	case u.Save:
		d.save()
	case d.timer == nil && u.Text != nil:
		d.startTimer()
	}
}

func (d *document) startTimer() {
	d.timer = time.AfterFunc(saveInterval, d.saveNow)
}

func (d *document) saveNow() {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.save()
}

// save writes what the file lacks, or tells the page why it can't. The caller
// holds the lock.
func (d *document) save() {
	d.stopTimer()
	if d.unsaved == nil {
		return
	}
	data := []byte(*d.unsaved)
	written := versionOf(data)
	_, onDisk, err := readVersion(d.file)
	// A deleted file is written again.
	if err == nil && onDisk != "" && onDisk != d.base && onDisk != written {
		d.tell(pageMessage{Type: "fileChanged"})
		return
	}
	if err == nil && onDisk != written {
		err = d.write(d.file, data)
	}
	if err != nil {
		d.tell(pageMessage{Type: "saveFailed", Error: err.Error()})
		d.startTimer()
		return
	}
	d.base, d.unsaved = written, nil
	d.tell(pageMessage{Type: "saved", Revision: d.revision})
}

func (d *document) write(file string, data []byte) error {
	perm := os.FileMode(0o644)
	if d.store.isDraft(file) {
		perm = 0o600
	}
	return pluginkit.WriteFile(file, data, perm)
}

// close saves the document for the last time. Changes its file can't take, as
// it was changed by something else or can't be written, go to a new draft, whose
// path is returned.
func (d *document) close() (recovered string) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.quiet = true
	d.save()
	d.stopTimer()
	if d.unsaved == nil {
		return ""
	}
	recovered = d.store.newDraft("")
	if err := d.write(recovered, []byte(*d.unsaved)); err != nil {
		pluginkit.Info(fmt.Sprintf("changes to %s lost: %v", d.file, err))
		return ""
	}
	pluginkit.Info(fmt.Sprintf("changes to %s that couldn't be saved to it are in %s", d.file, recovered))
	d.unsaved = nil
	return recovered
}

// moveTo writes the document to another file, which becomes its own, and saves
// what the file it leaves lacks there. It returns the file it left. On an error
// the document stays with its file.
func (d *document) moveTo(file, text string) (left string, err error) {
	if err := checkPath(file); err != nil {
		return "", err
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	// Whatever the file holds is replaced: the user agreed to it in the save dialog.
	data := []byte(text)
	if err := d.write(file, data); err != nil {
		return "", err
	}
	left = d.file
	if left != file {
		d.quiet = true
		d.save()
		d.quiet = false
	}
	d.stopTimer()
	d.file, d.base, d.unsaved = file, versionOf(data), nil
	return left, nil
}

// continueInDraft makes a new draft the document's file, with the text of `u`. The
// file it leaves isn't written. A document that is a draft already takes the text
// as any change.
func (d *document) continueInDraft(draft string, u update) (file string) {
	d.mu.Lock()
	if d.store.isDraft(d.file) {
		file = d.file
		d.mu.Unlock()
		d.apply(u)
		return file
	}
	defer d.mu.Unlock()
	d.file, d.base = draft, ""
	d.unsaved, d.revision = u.Text, u.Revision
	d.save()
	return draft
}

func (d *document) currentFile() string {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.file
}

// fileChanged tells the page about a version of the file it hasn't seen. The
// document's own saves come here too, as the version it knows.
func (d *document) fileChanged() {
	d.mu.Lock()
	defer d.mu.Unlock()
	_, onDisk, err := readVersion(d.file)
	if err == nil && onDisk != "" && onDisk != d.base {
		d.tell(pageMessage{Type: "fileChanged"})
	}
}

func (d *document) stopTimer() {
	if d.timer != nil {
		d.timer.Stop()
		d.timer = nil
	}
}

func (d *document) tell(message pageMessage) {
	if !d.quiet {
		pluginkit.TabMessage(d.tab, message)
	}
}

// checkPath refuses a relative path, which has nothing to be relative to: the
// app's working directory is undefined, and Deepscape resolves a config's paths.
func checkPath(path string) error {
	if !filepath.IsAbs(path) {
		return fmt.Errorf("the tab’s File setting must be a full path, not “%s”", path)
	}
	return nil
}

// readVersion reads a file along with its version: a hash of the contents, or ""
// for a file that doesn't exist.
func readVersion(path string) (data []byte, version string, err error) {
	if err := checkPath(path); err != nil {
		return nil, "", err
	}
	data, err = os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, "", nil
	}
	if err != nil {
		return nil, "", err
	}
	return data, versionOf(data), nil
}

func versionOf(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}
