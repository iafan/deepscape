// Package watch watches the folders a plugin app's open tabs use. It is a
// package of its own so that apps that watch nothing don't link FSEvents.
package watch

import (
	"log"
	"maps"
	"path/filepath"
	"slices"
	"strings"
	"sync"

	fsevents "github.com/iafan/go-fsevents"
)

// Dirs watches a set of directory trees with a single FSEvents stream. An app
// sets it from `pluginkit.ArgsStore`'s change callback to the folders its open
// tabs use, and maps each changed file back to the tabs it concerns.
type Dirs struct {
	onChange func(paths []string)

	mu      sync.Mutex
	dirs    map[string]string // watched dir as given → its resolved path
	watcher *fsevents.Watcher
}

// NewDirs returns a Dirs watching nothing yet. `onChange` receives each
// coalesced batch of changed file paths, spelled under the dirs as given to
// `Set`, so they compare equal to paths built from a tab's args.
func NewDirs(onChange func(paths []string)) *Dirs {
	return &Dirs{onChange: onChange}
}

// Set watches exactly `dirs`; empty entries and duplicates are ignored. The
// stream restarts only when the set differs, since a restart drops the events
// in flight.
func (d *Dirs) Set(dirs []string) {
	want := map[string]string{}
	for _, dir := range dirs {
		if dir == "" {
			continue
		}
		real, err := filepath.EvalSymlinks(dir)
		if err != nil {
			real = dir
		}
		want[dir] = real
	}

	d.mu.Lock()
	defer d.mu.Unlock()
	if maps.Equal(want, d.dirs) {
		return
	}
	if d.watcher != nil {
		d.watcher.Stop()
		d.watcher = nil
	}
	d.dirs = want
	if len(want) == 0 {
		return
	}

	w := fsevents.New(slices.Sorted(maps.Keys(want)), 0.2, 16, true)
	if err := w.Start(); err != nil {
		log.Printf("fsevents: %v", err)
		return
	}
	d.watcher = w
	go func() {
		for ev := range w.Events {
			d.onChange(d.asGiven(ev.Paths))
		}
	}()
}

// asGiven respells event paths, which FSEvents reports resolved (/private/tmp
// for /tmp), under each watched dir that contains them as given to `Set`.
// A path under two watched dirs (nested, or one reached through a symlink)
// appears once per dir.
func (d *Dirs) asGiven(paths []string) []string {
	d.mu.Lock()
	dirs := maps.Clone(d.dirs)
	d.mu.Unlock()

	var out []string
	for _, p := range paths {
		for dir, real := range dirs {
			if p == real {
				out = append(out, dir)
			} else if rest, ok := strings.CutPrefix(p, real+string(filepath.Separator)); ok {
				out = append(out, filepath.Join(dir, rest))
			}
		}
	}
	return out
}
