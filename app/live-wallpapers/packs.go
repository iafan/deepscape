package main

import (
	"archive/zip"
	"encoding/json"
	"io"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	fsevents "github.com/iafan/go-fsevents"
)

// wallpaper is one entry of a pack's manifest.json.
type wallpaper struct {
	ID    string `json:"id"`
	Title string `json:"title"`
}

// pack is one installed wallpaper pack: a .zip, or a folder (a development
// checkout, usually symlinked in). Either way its files are served as an
// fs.FS rooted at the pack's index.html.
type pack struct {
	ID         string
	Name       string
	Wallpapers []wallpaper
	fsys       fs.FS
	closer     io.Closer // the open zip; nil for a folder
	// realPath is the pack's symlink-resolved location. FSEvents reports real
	// paths, so it is what matches a change event to the pack it touched.
	realPath string
	// stamp identifies a zip's contents (size + mtime), so a rescan can tell a
	// replaced zip from an untouched one. Unused for folders, whose changes are
	// matched by event path instead.
	stamp string
}

func (p *pack) hasWallpaper(id string) bool {
	for _, w := range p.Wallpapers {
		if w.ID == id {
			return true
		}
	}
	return false
}

// packRegistry holds the packs installed in one folder and keeps them current
// as packs are added, removed, replaced or (for folders) edited.
type packRegistry struct {
	root string

	mu    sync.RWMutex
	packs []*pack // sorted by ID
	// scanned is set by the first rescan, which finds what is installed
	// rather than a change, so it reports nothing.
	scanned bool

	// onChange receives the IDs of packs that appeared, disappeared or changed
	// content after a rescan, and whether the packs or their wallpapers, as
	// listed by ID and name, changed. Editing a pack's scripts changes its
	// content but not the listing.
	onChange func(changed map[string]bool, listingChanged bool)

	watcher     *fsevents.Watcher
	watchedKeys string
}

func newPackRegistry(root string) *packRegistry {
	return &packRegistry{root: root}
}

func (r *packRegistry) start() {
	os.MkdirAll(r.root, 0o755)
	r.rescan(nil)
}

func (r *packRegistry) stop() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.watcher != nil {
		r.watcher.Stop()
		r.watcher = nil
	}
}

// list returns the installed packs, sorted by ID.
func (r *packRegistry) list() []*pack {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return append([]*pack(nil), r.packs...)
}

func (r *packRegistry) get(id string) *pack {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, p := range r.packs {
		if p.ID == id {
			return p
		}
	}
	return nil
}

// serve writes one file of a pack. The read lock spans the whole read, so a
// rescan can't close a zip out from under a response in flight.
func (r *packRegistry) serve(id string, fn func(p *pack)) bool {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, p := range r.packs {
		if p.ID == id {
			fn(p)
			return true
		}
	}
	return false
}

// rescan reloads the pack list. `touched` holds the real paths an FSEvents
// batch reported; a folder pack containing one of them counts as changed.
func (r *packRegistry) rescan(touched []string) {
	entries, err := os.ReadDir(r.root)
	if err != nil {
		log.Printf("packs: %v", err)
	}

	r.mu.Lock()
	before := listing(r.packs)
	previous := map[string]*pack{}
	for _, p := range r.packs {
		previous[p.ID] = p
	}

	// A folder wins over a zip of the same name, so a development checkout
	// can shadow an installed copy of its pack.
	found := map[string]*pack{}
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		path := filepath.Join(r.root, name)
		info, err := os.Stat(path) // follows a symlinked pack folder
		if err != nil {
			continue
		}
		switch {
		case info.IsDir():
			if p := r.loadFolder(name, path); p != nil {
				found[p.ID] = p
			}
		case strings.EqualFold(filepath.Ext(name), ".zip"):
			id := strings.TrimSuffix(name, filepath.Ext(name))
			if _, isFolder := found[id]; isFolder {
				continue
			}
			stamp := info.ModTime().Format(time.RFC3339Nano) + "/" + strconv.FormatInt(info.Size(), 10)
			if old := previous[id]; old != nil && old.closer != nil && old.stamp == stamp {
				found[id] = old // untouched zip: keep it open
				continue
			}
			if p := r.loadZip(id, path, stamp); p != nil {
				found[id] = p
			}
		}
	}

	changed := map[string]bool{}
	for id, old := range previous {
		p := found[id]
		if p == nil || p != old {
			changed[id] = true
		}
		if old.closer != nil && p != old {
			old.closer.Close()
		}
	}
	for id, p := range found {
		if previous[id] == nil {
			changed[id] = true
		}
		if p.closer == nil {
			for _, t := range touched {
				if t == p.realPath || strings.HasPrefix(t, p.realPath+"/") {
					changed[id] = true
				}
			}
		}
	}

	r.packs = r.packs[:0]
	for _, p := range found {
		r.packs = append(r.packs, p)
	}
	sort.Slice(r.packs, func(i, j int) bool { return r.packs[i].ID < r.packs[j].ID })
	r.rewatchLocked()
	listingChanged := listing(r.packs) != before
	first := !r.scanned
	r.scanned = true
	r.mu.Unlock()

	if !first && len(changed) > 0 && r.onChange != nil {
		r.onChange(changed, listingChanged)
	}
}

// listing identifies what the pack and wallpaper pickers show — every pack's
// ID and name and its wallpapers' IDs and titles — so a rescan can tell
// whether it changed. packs must be sorted.
func listing(packs []*pack) string {
	var b strings.Builder
	for _, p := range packs {
		b.WriteString(p.ID + "\x00" + p.Name + "\x00")
		for _, w := range p.Wallpapers {
			b.WriteString(w.ID + "\x00" + w.Title + "\x00")
		}
		b.WriteString("\x01")
	}
	return b.String()
}

func (r *packRegistry) loadFolder(id, path string) *pack {
	real, err := filepath.EvalSymlinks(path)
	if err != nil {
		return nil
	}
	fsys := os.DirFS(real)
	p, err := readManifest(id, fsys)
	if err != nil {
		log.Printf("packs: %s: %v", id, err)
		return nil
	}
	p.realPath = real
	return p
}

func (r *packRegistry) loadZip(id, path, stamp string) *pack {
	zr, err := zip.OpenReader(path)
	if err != nil {
		log.Printf("packs: %s: %v", id, err)
		return nil
	}
	p, err := readManifest(id, zr)
	if err != nil {
		log.Printf("packs: %s: %v", id, err)
		zr.Close()
		return nil
	}
	p.closer = zr
	p.stamp = stamp
	p.realPath, _ = filepath.EvalSymlinks(path)
	return p
}

func readManifest(id string, fsys fs.FS) (*pack, error) {
	data, err := fs.ReadFile(fsys, "manifest.json")
	if err != nil {
		return nil, err
	}
	var m struct {
		Name       string      `json:"name"`
		Wallpapers []wallpaper `json:"wallpapers"`
	}
	if err := json.Unmarshal(data, &m); err != nil {
		return nil, err
	}
	if m.Name == "" {
		m.Name = id
	}
	for i, w := range m.Wallpapers {
		if w.Title == "" {
			m.Wallpapers[i].Title = w.ID
		}
	}
	return &pack{ID: id, Name: m.Name, Wallpapers: m.Wallpapers, fsys: fsys}, nil
}

// rewatchLocked points the FSEvents watcher at the packs folder plus every
// folder pack's real location: FSEvents doesn't follow symlinks, so edits in a
// symlinked development checkout would otherwise go unnoticed. The watcher is
// rebuilt only when that set of paths changes.
func (r *packRegistry) rewatchLocked() {
	root, err := filepath.EvalSymlinks(r.root)
	if err != nil {
		root = r.root
	}
	paths := []string{root}
	for _, p := range r.packs {
		if p.closer == nil && !strings.HasPrefix(p.realPath, root+"/") {
			paths = append(paths, p.realPath)
		}
	}
	key := strings.Join(paths, "\x00")
	if key == r.watchedKeys {
		return
	}
	if r.watcher != nil {
		r.watcher.Stop()
	}
	r.watchedKeys = key
	w := fsevents.New(paths, 0.3, 16, false)
	if err := w.Start(); err != nil {
		log.Printf("packs: watch: %v", err)
		r.watcher = nil
		return
	}
	r.watcher = w
	go func() {
		for ev := range w.Events {
			// Rescan off the watcher goroutine: rescan may replace (and stop)
			// this very watcher.
			go r.rescan(cleanPaths(ev.Paths))
		}
	}()
}

// cleanPaths strips the trailing slash FSEvents puts on directory paths.
func cleanPaths(paths []string) []string {
	out := make([]string, len(paths))
	for i, p := range paths {
		out[i] = filepath.Clean(p)
	}
	return out
}
