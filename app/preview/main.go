package main

import (
	"embed"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

// frontendFS holds the views' script and stylesheet, built from frontend/ (see
// README.md).
//
//go:embed frontend/dist
var frontendFS embed.FS

// server holds all state for the preview app. A tab's `file` arg is the file
// it previews, its optional `root` arg the folder its paths resolve against
// (rootOf), and its `watch` arg lists globs, relative to that file's folder,
// of further files whose changes reload the preview. The folders of the open
// tabs' files are watched.
type server struct {
	token   string
	tabs    *pluginkit.ArgsStore
	watcher *watch.Dirs
}

func newServer(tok string) *server {
	s := &server{token: tok}
	s.watcher = watch.NewDirs(s.notifyBatch)
	s.tabs = pluginkit.NewArgsStore(s.watchTabs)
	return s
}

// watchTabs watches the folder of every open tab's file.
func (s *server) watchTabs(all map[string]map[string]string) {
	dirs := make([]string, 0, len(all))
	for _, args := range all {
		dirs = append(dirs, filepath.Dir(args["file"]))
	}
	s.watcher.Set(dirs)
}

// notifyBatch tells each tab whose preview depends on one of the changed files
// to refetch it.
func (s *server) notifyBatch(paths []string) {
	for uuid, args := range s.tabs.All() {
		for _, p := range paths {
			if shouldReload(args, p) {
				pluginkit.TabMessage(uuid, map[string]string{"type": "fetch"})
				break // one reload per tab per batch
			}
		}
	}
}

// shouldReload reports whether a change to `changedPath` affects the preview
// of a tab with `args`: the previewed file itself, or a file its `watch` globs
// match.
func shouldReload(args map[string]string, changedPath string) bool {
	filePath := args["file"]
	if filePath == changedPath {
		return true
	}
	rel, err := filepath.Rel(filepath.Dir(filePath), changedPath)
	if err != nil {
		return false
	}
	for _, pattern := range watchPatterns(args) {
		if matched, _ := filepath.Match(pattern, rel); matched {
			return true
		}
	}
	return false
}

// watchPatterns parses a tab's `watch` arg (comma-separated globs).
func watchPatterns(args map[string]string) []string {
	var patterns []string
	for _, p := range strings.Split(args["watch"], ",") {
		if p = strings.TrimSpace(p); p != "" {
			patterns = append(patterns, p)
		}
	}
	return patterns
}

// fileFolderOf is the folder of a tab's file, which the paths of the files beside it are
// relative to.
func fileFolderOf(args map[string]string) string {
	return filepath.Dir(args["file"])
}

// rootOf returns the folder a tab's paths resolve against: its `root` arg when that holds the
// tab's file, otherwise the file's own folder. A Markdown file's `/…` paths start from it, as on
// GitHub, an HTML file's `../` paths climb up to it, and the tab serves no file outside it
// (handleFile). A leading `~` expands to the home folder, like the file browser's `root`
// (rootOf in app/file-browser/folder.go).
func rootOf(args map[string]string) string {
	dir := fileFolderOf(args)
	root := args["root"]
	if root == "" {
		return dir
	}
	if root == "~" || strings.HasPrefix(root, "~/") {
		home, _ := os.UserHomeDir()
		root = filepath.Join(home, root[1:])
	}
	root, err := filepath.Abs(root)
	if err != nil {
		return dir
	}
	if absDir, err := filepath.Abs(dir); err == nil && within(root, absDir) {
		return root
	}
	return dir
}

// within reports whether `path` is `base` or lies under it; both are absolute and clean.
func within(base, path string) bool {
	rel, err := filepath.Rel(base, path)
	return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

// filePath returns the file a tab previews; false when the tab isn't open.
func (s *server) filePath(uuid string) (string, bool) {
	args, ok := s.tabs.Args(uuid)
	return args["file"], ok
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := newServer(token)
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove}
	})
}
