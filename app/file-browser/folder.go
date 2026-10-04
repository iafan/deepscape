package main

import (
	"errors"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"syscall"
)

// entry is one item of a folder listing, as the page gets it.
type entry struct {
	Name string `json:"name"`
	// Dir is true for a folder, or a link to one.
	Dir bool `json:"dir,omitempty"`
	// Link is true for a symbolic link; a broken one lists as a file.
	Link bool `json:"link,omitempty"`
	Size int64 `json:"size"`
	// Modified is the last modification time, in unix seconds.
	Modified int64 `json:"modified"`
}

// rootOf returns the folder a tab browses: its `root` arg, else the project folder
// (DS_PATH), else the home folder. A leading `~` expands to the home folder, as the
// Edit dialog does for a typed path.
func rootOf(args map[string]string) string {
	root := args["root"]
	if root == "" {
		root = os.Getenv("DS_PATH")
	}
	home, _ := os.UserHomeDir()
	if root == "" {
		root = home
	} else if root == "~" || strings.HasPrefix(root, "~/") {
		root = filepath.Join(home, root[1:])
	}
	if abs, err := filepath.Abs(root); err == nil {
		root = abs
	}
	return root
}

// cleanDir normalizes a `dir` arg — a folder under the root, slash-separated — to the form
// the page and the args keep: no leading or trailing slash, "" for the root itself. Cleaning
// it as an absolute path clamps `..` at the root, so a hand-edited arg can't leave it.
func cleanDir(dir string) string {
	return strings.TrimPrefix(path.Clean("/"+filepath.ToSlash(dir)), "/")
}

// folderPath is the absolute path of `dir` under `root`.
func folderPath(root, dir string) string {
	return filepath.Join(root, filepath.FromSlash(dir))
}

// listFolder lists `dir` under `root`. A folder that is gone — deleted while shown, or
// saved in the tab's args before it was — gives way to its nearest existing parent, so
// the tab lands somewhere useful; `shown` is the folder actually listed.
func listFolder(root, dir string) (shown string, entries []entry, err error) {
	dir = cleanDir(dir)
	for {
		entries, err = readFolder(folderPath(root, dir))
		gone := errors.Is(err, fs.ErrNotExist) || errors.Is(err, syscall.ENOTDIR)
		if !gone || dir == "" {
			return dir, entries, err
		}
		if dir = path.Dir(dir); dir == "." {
			dir = ""
		}
	}
}

// readFolder reads a folder's entries, unsorted: the page sorts them, in the order the
// user's locale gives names. A link is listed as what it points to, so a linked folder
// can be entered.
func readFolder(folder string) ([]entry, error) {
	items, err := os.ReadDir(folder)
	if err != nil {
		return nil, err
	}
	entries := make([]entry, 0, len(items))
	for _, item := range items {
		info, err := item.Info()
		if err != nil {
			continue // removed since the folder was read
		}
		e := entry{Name: item.Name(), Link: item.Type()&fs.ModeSymlink != 0}
		if e.Link {
			if target, err := os.Stat(filepath.Join(folder, item.Name())); err == nil {
				info = target
			}
		}
		e.Dir = info.IsDir()
		e.Size = info.Size()
		e.Modified = info.ModTime().Unix()
		entries = append(entries, e)
	}
	return entries, nil
}
