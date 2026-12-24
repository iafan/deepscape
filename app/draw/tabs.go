package main

import (
	"errors"
	"maps"
	"path/filepath"

	"github.com/iafan/deepscape-pluginkit"
)

// The args of a tab. `file` is the SVG file it draws on, absent for an untitled
// drawing. `draft` names the tab's draft (see draft): the app adds it to the
// args because those are what Deepscape saves with a tab, whose UUID is new
// after each launch. The manifest doesn't declare it, so the Edit dialog
// doesn't show it.
const (
	fileArg  = "file"
	draftArg = "draft"
)

// openTab opens the document of a loading page, giving the tab a draft of its
// own if it has none or can't use the one its args name.
func (s *server) openTab(tab string, args map[string]string) error {
	s.openMu.Lock()
	defer s.openMu.Unlock()

	// A reloaded page's document is saved first, maybe to a file the tab is leaving.
	s.closeDocument(tab)

	file := args[fileArg]
	if file != "" {
		file = filepath.Clean(file)
	}
	// A page reloaded before it got its draft's id into its URL arrives without one.
	known, _ := s.tabs.Args(tab)
	id := args[draftArg]
	if !draftID.MatchString(id) {
		id = known[draftArg]
	}
	if id == "" {
		id = newDraftID()
	}
	found, err := s.drafts.load(id)
	if err != nil {
		return err
	}

	switch {
	case found.File == file && s.draftOpenElsewhere(tab, id):
		// A duplicated tab has the original's args, and goes on from a copy.
		id = newDraftID()
		err = s.drafts.save(id, found)
	case found.File == file:
	case !filepath.IsAbs(found.File) && found.SVG != "" && !exists(file):
		// An untitled drawing given a new file goes into it, as does one whose File
		// setting was a path that can't be used (see document.load).
		found = draft{File: file, SVG: found.SVG, View: found.View}
		err = s.drafts.save(id, found)
	default:
		// Another file, or one with contents of its own. A drawing that is only in
		// the draft stays there, under its id.
		if found.SVG != "" || s.draftOpenElsewhere(tab, id) {
			id = newDraftID()
		}
		found = draft{File: file}
	}
	if err != nil {
		return err
	}

	s.docsMu.Lock()
	s.docs[tab] = &document{tab: tab, id: id, drafts: s.drafts, draft: found}
	s.docsMu.Unlock()

	if args[draftArg] != id {
		args = maps.Clone(args)
		args[draftArg] = id
		pluginkit.SaveArgs(tab, args)
	}
	s.tabs.Set(tab, args)
	return nil
}

// saveTo moves a tab's drawing to the file at `path`, which becomes the tab's.
// The tab's args change here rather than with a page load (see setArgs): the page
// stays, with its undo history.
func (s *server) saveTo(tab, path string, u update) error {
	s.openMu.Lock()
	defer s.openMu.Unlock()
	doc := s.document(tab)
	args, ok := s.tabs.Args(tab)
	if doc == nil || !ok {
		return errors.New("the tab is closed")
	}
	path = filepath.Clean(path)
	if err := doc.moveTo(path, u); err != nil {
		return err
	}
	args = maps.Clone(args)
	args[fileArg] = path
	s.tabs.Set(tab, args)
	pluginkit.SaveArgs(tab, args)
	return nil
}

func exists(file string) bool {
	_, version, err := readVersion(file)
	return err != nil || version != ""
}

func (s *server) draftOpenElsewhere(tab, id string) bool {
	for other, args := range s.tabs.All() {
		if other != tab && args[draftArg] == id {
			return true
		}
	}
	return false
}

func (s *server) document(tab string) *document {
	s.docsMu.Lock()
	defer s.docsMu.Unlock()
	return s.docs[tab]
}

func (s *server) allDocuments() []*document {
	s.docsMu.Lock()
	defer s.docsMu.Unlock()
	all := make([]*document, 0, len(s.docs))
	for _, doc := range s.docs {
		all = append(all, doc)
	}
	return all
}

func (s *server) closeDocument(tab string) {
	doc := s.document(tab)
	if doc == nil {
		return
	}
	doc.close()
	s.docsMu.Lock()
	delete(s.docs, tab)
	s.docsMu.Unlock()
}

// closeTab saves before the tab is removed, as Deepscape may stop an app whose
// last tab is gone.
func (s *server) closeTab(tab string) {
	s.closeDocument(tab)
	s.tabs.Remove(tab)
}

func (s *server) saveAll() {
	for _, doc := range s.allDocuments() {
		doc.saveNow()
	}
}

// urlMessage gives a page its new args to write into its own URL (Deepscape
// leaves it alone), so a reload keeps them.
type urlMessage struct {
	Type  string `json:"type"`
	Query string `json:"query"`
}

// setArgs handles a tab's changed args (the stdin `args` event). The page
// reloads on another file; it may still have strokes for the old one, so the
// tab's args and document change with the page load (see `pluginkit.ArgsStore`).
func (s *server) setArgs(tab string, args map[string]string) {
	known, ok := s.tabs.Args(tab)
	if !ok {
		return
	}
	if args[draftArg] != known[draftArg] {
		// The Edit dialog saves only the args the manifest declares. Deepscape
		// answers this with another `args` event.
		restored := map[string]string{}
		maps.Copy(restored, args)
		restored[draftArg] = known[draftArg]
		pluginkit.SaveArgs(tab, restored)
		return
	}
	if args[fileArg] != known[fileArg] {
		pluginkit.ArgsChanged(tab, args)
		return
	}
	s.tabs.Set(tab, args)
	pluginkit.TabMessage(tab, urlMessage{Type: "url", Query: pluginkit.EncodeQuery(args)})
}

// watchFiles watches the folder of every open tab's file.
func (s *server) watchFiles(all map[string]map[string]string) {
	var dirs []string
	for _, args := range all {
		if file := args[fileArg]; file != "" {
			dirs = append(dirs, filepath.Dir(file))
		}
	}
	s.watcher.Set(dirs)
}

func (s *server) filesChanged(paths []string) {
	changed := map[string]bool{}
	for _, path := range paths {
		changed[path] = true
	}
	for tab, args := range s.tabs.All() {
		if file := args[fileArg]; file != "" && changed[filepath.Clean(file)] {
			if doc := s.document(tab); doc != nil {
				doc.fileChanged()
			}
		}
	}
}
