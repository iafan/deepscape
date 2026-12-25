// Package document keeps the documents open in an app's tabs in files: a tab's
// `file` arg names its file, which the app's page edits. The page sends its
// changes as they're made; they are saved to the file at intervals, and a file
// that something else changes is brought to the page. A tab without a file gets
// a draft: a file in the app's own folder, no different from any other, until
// the user saves the document somewhere.
//
// An app's page uses it through the scripts in web/ (see `ServeScript`). It is a
// package of its own so that apps without documents don't link FSEvents.
package document

import (
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"maps"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

//go:embed web/*.js
var webFS embed.FS

// ServeScript serves a page script of the package: document-sync.js or
// file-dialogs.js.
func ServeScript(w http.ResponseWriter, r *http.Request, name string) {
	pluginkit.ServeEmbedded(w, r, webFS, "web", name)
}

// fileArg is the arg naming a tab's file. The manifest declares it as a `file`
// property, so a config's relative path arrives resolved.
const fileArg = "file"

// lastChangesDelay is how long a closed tab's document waits for what its page
// sends on its way out, which can arrive after the tab's `close` event. It is
// well within the time Deepscape gives an app whose last tab has closed.
const lastChangesDelay = 500 * time.Millisecond

// maxRequestSize bounds a request, which can carry a whole document.
const maxRequestSize = 256 << 20

// Store holds the documents of an app's open tabs.
type Store struct {
	draftDir string
	draftExt string
	tabs     *pluginkit.ArgsStore
	watcher  *watch.Dirs

	mu   sync.Mutex
	docs map[string]*document // by tab
}

// NewStore returns a store that puts drafts in `draftDir`, under names ending in
// `draftExt` (".svg").
func NewStore(draftDir, draftExt string) *Store {
	s := &Store{draftDir: draftDir, draftExt: draftExt, docs: map[string]*document{}}
	s.watcher = watch.NewDirs(s.filesChanged)
	s.tabs = pluginkit.NewArgsStore(s.watchFiles)
	return s
}

// Hooks are the store's handlers for an app that keeps nothing else per tab.
func (s *Store) Hooks() pluginkit.Hooks {
	return pluginkit.Hooks{OnClose: s.closeTab, OnArgs: s.setArgs, OnExit: s.closeAll}
}

// Open opens the document of a loading page.
func (s *Store) Open(tab string, args map[string]string) {
	// A reloaded page's document is saved first, maybe to a file the tab is leaving.
	recovered := s.closeDocument(s.document(tab))

	file := args[fileArg]
	if file == "" {
		// A page reloaded before it got its draft into its URL arrives without one.
		known, _ := s.tabs.Args(tab)
		if file = known[fileArg]; file == "" {
			file = s.newDraft("")
		}
		args = withFile(args, file)
		pluginkit.SaveArgs(tab, args)
	}

	s.mu.Lock()
	s.docs[tab] = &document{store: s, tab: tab, file: filepath.Clean(file), recovered: recovered}
	s.mu.Unlock()
	s.tabs.Set(tab, args)
}

func withFile(args map[string]string, file string) map[string]string {
	changed := map[string]string{}
	maps.Copy(changed, args)
	changed[fileArg] = file
	return changed
}

// maxDraftName leaves room for the id in a file name, which can have 255 bytes.
const maxDraftName = 200

// newDraft names a draft. Its file comes with the first change. `name`, if any,
// is the file name to offer when the user saves it; the page reads it back from
// the draft's own name (see `suggestedName` in document-sync.js).
func (s *Store) newDraft(name string) string {
	b := make([]byte, 8)
	rand.Read(b)
	id := hex.EncodeToString(b)
	if name == "" || name != filepath.Base(name) || len(name) > maxDraftName {
		return filepath.Join(s.draftDir, id+s.draftExt)
	}
	return filepath.Join(s.draftDir, id+"-"+name)
}

func (s *Store) isDraft(file string) bool {
	return filepath.Dir(file) == s.draftDir
}

func (s *Store) document(tab string) *document {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.docs[tab]
}

func (s *Store) allDocuments() []*document {
	s.mu.Lock()
	defer s.mu.Unlock()
	all := make([]*document, 0, len(s.docs))
	for _, doc := range s.docs {
		all = append(all, doc)
	}
	return all
}

// closeDocument saves and forgets a document. It returns the draft that the
// changes went to if the file couldn't take them (see document.close).
func (s *Store) closeDocument(doc *document) (recovered string) {
	if doc == nil {
		return ""
	}
	recovered = doc.close()
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.docs[doc.tab] == doc {
		delete(s.docs, doc.tab)
	}
	return recovered
}

func (s *Store) closeTab(tab string) {
	doc := s.document(tab)
	time.AfterFunc(lastChangesDelay, func() { s.closeDocument(doc) })
	s.tabs.Remove(tab)
}

func (s *Store) closeAll() {
	for _, doc := range s.allDocuments() {
		s.closeDocument(doc)
	}
}

// urlMessage gives a page its new args to write into its own URL (Deepscape
// leaves it alone), so a reload keeps them.
type urlMessage struct {
	Type  string `json:"type"`
	Query string `json:"query"`
}

// setArgs handles a tab's changed args (the stdin `args` event). The page
// reloads on another file; it may still have changes for the old one, so the
// tab's args and document change with the page load (see `pluginkit.ArgsStore`).
func (s *Store) setArgs(tab string, args map[string]string) {
	known, ok := s.tabs.Args(tab)
	if !ok {
		return
	}
	if args[fileArg] == "" {
		// The file was cleared in the Edit dialog. Deepscape answers this with
		// another `args` event.
		pluginkit.SaveArgs(tab, withFile(args, s.newDraft("")))
		return
	}
	if args[fileArg] != known[fileArg] {
		pluginkit.ArgsChanged(tab, args)
		return
	}
	s.tabs.Set(tab, args)
	pluginkit.TabMessage(tab, urlMessage{Type: "url", Query: pluginkit.EncodeQuery(args)})
}

// saveTo moves a tab's document to `choice.Path`, which becomes the tab's file.
// The tab's args change here rather than with a page load (see setArgs): the
// page stays, with its undo history.
func (s *Store) saveTo(tab string, doc *document, choice fileChoice) error {
	args, ok := s.tabs.Args(tab)
	if !ok {
		return errors.New("the tab is closed")
	}
	path := filepath.Clean(choice.Path)
	left, err := doc.moveTo(path, *choice.Text)
	if err != nil {
		return err
	}
	args = withFile(args, path)
	s.tabs.Set(tab, args)
	pluginkit.SaveArgs(tab, args)

	// A draft only stands in for a file the user hasn't chosen. A duplicated tab
	// may still show it.
	if left != path && s.isDraft(left) && !s.isOpen(left) {
		if err := os.Remove(left); err != nil && !errors.Is(err, os.ErrNotExist) {
			pluginkit.Info("draft not removed: " + err.Error())
		}
	}
	return nil
}

// draftChoice asks for the tab to go on in a new draft, with the page's changed
// document. Name is the file name to offer for it.
type draftChoice struct {
	update
	Name string `json:"name"`
}

// continueInDraft moves a tab to a new draft and returns the draft's path. As
// with saveTo, the page stays.
func (s *Store) continueInDraft(tab string, doc *document, choice draftChoice) (string, error) {
	if choice.Text == nil {
		return "", errors.New("no text")
	}
	args, ok := s.tabs.Args(tab)
	if !ok {
		return "", errors.New("the tab is closed")
	}
	draft := doc.continueInDraft(s.newDraft(choice.Name), choice.update)
	args = withFile(args, draft)
	s.tabs.Set(tab, args)
	pluginkit.SaveArgs(tab, args)
	return draft, nil
}

func (s *Store) isOpen(file string) bool {
	for _, doc := range s.allDocuments() {
		if doc.currentFile() == file {
			return true
		}
	}
	return false
}

// watchFiles watches the folder of every open tab's file.
func (s *Store) watchFiles(all map[string]map[string]string) {
	var dirs []string
	for _, args := range all {
		if file := args[fileArg]; filepath.IsAbs(file) {
			dirs = append(dirs, filepath.Dir(file))
		}
	}
	s.watcher.Set(dirs)
}

func (s *Store) filesChanged(paths []string) {
	changed := map[string]bool{}
	for _, path := range paths {
		changed[path] = true
	}
	for _, doc := range s.allDocuments() {
		if changed[doc.currentFile()] {
			doc.fileChanged()
		}
	}
}

// fileChoice is a file the user picked for the tab: to save the document to,
// when it comes with its text, else to open.
type fileChoice struct {
	Path string  `json:"path"`
	Text *string `json:"text"`
}

// Serve answers a request for <tab>/<name>, and returns false when `name` isn't
// one of the store's:
//
//	document  GET: what the page starts from (see contents)
//	          POST: a change the page reports (see update)
//	file      POST: another file for the tab (see fileChoice)
//	draft     POST: a change that goes to a new draft (see draftChoice)
func (s *Store) Serve(w http.ResponseWriter, r *http.Request, tab, name string) bool {
	if name != "document" && name != "file" && name != "draft" {
		return false
	}
	doc := s.document(tab)
	if doc == nil {
		http.NotFound(w, r)
		return true
	}

	var err error
	switch {
	case name == "document" && r.Method == http.MethodGet:
		var loaded contents
		if loaded, err = doc.load(); err == nil {
			pluginkit.WriteJSON(w, loaded)
			return true
		}
	case name == "document" && r.Method == http.MethodPost:
		var u update
		if err = decode(w, r, &u); err == nil {
			doc.apply(u)
		}
	case name == "file" && r.Method == http.MethodPost:
		var choice fileChoice
		if err = decode(w, r, &choice); err != nil {
			break
		}
		if choice.Text != nil {
			err = s.saveTo(tab, doc, choice)
		} else if !s.tabs.Save(tab, map[string]string{fileArg: choice.Path}) {
			// Args saved with another file reload the page (see setArgs).
			err = errors.New("the tab is closed")
		}
	case name == "draft" && r.Method == http.MethodPost:
		var choice draftChoice
		if err = decode(w, r, &choice); err != nil {
			break
		}
		var path string
		if path, err = s.continueInDraft(tab, doc, choice); err == nil {
			pluginkit.WriteJSON(w, map[string]string{"path": path})
			return true
		}
	default:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return true
	}
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return true
	}
	w.WriteHeader(http.StatusNoContent)
	return true
}

func decode(w http.ResponseWriter, r *http.Request, v any) error {
	return json.NewDecoder(http.MaxBytesReader(w, r.Body, maxRequestSize)).Decode(v)
}
