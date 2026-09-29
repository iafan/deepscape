package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// emptyTree is git's well-known hash of the empty tree: the base a repository
// with no commits yet diffs against, so its files read as added.
const emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

// maxDiffBytes bounds the diff a page is sent, so a generated or minified file
// doesn't stall the diff pane.
const maxDiffBytes = 4 << 20

// maxCountBytes bounds the untracked file whose lines are counted; a larger one
// is listed without counts, like a binary.
const maxCountBytes = 16 << 20

// change is one changed file of the work tree against HEAD, staged or not.
type change struct {
	Path string `json:"path"`
	// From is the path a renamed or copied file had in HEAD.
	From string `json:"from,omitempty"`
	// Status is modified, added, deleted, renamed, copied, untracked or conflicted.
	Status  string `json:"status"`
	Added   int    `json:"added"`
	Deleted int    `json:"deleted"`
	// Binary files have no line counts.
	Binary bool `json:"binary,omitempty"`
}

// summary is what the list shows: the repository and its changed files.
type summary struct {
	Name   string   `json:"name"`
	Branch string   `json:"branch"`
	Files  []change `json:"files"`
}

// fileDiff is what the diff pane shows for one file.
type fileDiff struct {
	Path string `json:"path"`
	From string `json:"from,omitempty"`
	// Diff is git's unified diff of the file, cut at maxDiffBytes (Truncated).
	Diff      string `json:"diff"`
	Truncated bool   `json:"truncated,omitempty"`
}

// git runs a git command in `dir`. The error carries git's own message.
func git(ctx context.Context, dir string, args ...string) ([]byte, error) {
	cmd := exec.CommandContext(ctx, "git", append([]string{"-c", "core.quotepath=off"}, args...)...)
	cmd.Dir = dir
	// The watched folder includes .git/index: a git that refreshed the index on
	// every read would change it and fire the watcher again, in a loop. Paths
	// are file names, never patterns, so a `[` or `*` in one matches itself.
	cmd.Env = append(os.Environ(), "GIT_OPTIONAL_LOCKS=0", "GIT_LITERAL_PATHSPECS=1")
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return out, fmt.Errorf("%s: %w", msg, err)
		}
		return out, err
	}
	return out, nil
}

// repoRoot is the top of the work tree holding `dir`. git reports paths from
// there, so every command runs there.
func repoRoot(ctx context.Context, dir string) (string, error) {
	if dir == "" {
		return "", errors.New("no repository folder set")
	}
	out, err := git(ctx, dir, "rev-parse", "--show-toplevel")
	if err != nil {
		return "", errors.New("not a git repository")
	}
	return strings.TrimSpace(string(out)), nil
}

// diffBase is what the work tree is compared with: HEAD, or the empty tree
// before the first commit.
func diffBase(ctx context.Context, root string) string {
	if _, err := git(ctx, root, "rev-parse", "--verify", "-q", "HEAD"); err != nil {
		return emptyTree
	}
	return "HEAD"
}

// branch names the checked-out branch, or the commit a detached HEAD is at.
func branch(ctx context.Context, root string) string {
	if out, err := git(ctx, root, "symbolic-ref", "--short", "-q", "HEAD"); err == nil {
		return strings.TrimSpace(string(out))
	}
	if out, err := git(ctx, root, "rev-parse", "--short", "HEAD"); err == nil {
		return strings.TrimSpace(string(out))
	}
	return ""
}

// changes lists the files that differ from HEAD in the repository holding
// `dir`, sorted by path: tracked changes staged or not, and untracked files.
func changes(ctx context.Context, dir string) (summary, error) {
	root, err := repoRoot(ctx, dir)
	if err != nil {
		return summary{}, err
	}
	status, err := git(ctx, root, "status", "--porcelain=v1", "-z", "-uall")
	if err != nil {
		return summary{}, err
	}
	numstat, err := git(ctx, root, "diff", diffBase(ctx, root), "-M", "--numstat", "-z", "--no-ext-diff")
	if err != nil {
		return summary{}, err
	}
	counts := parseNumstat(numstat)

	files := parseStatus(status)
	for i := range files {
		f := &files[i]
		if f.Status == "untracked" {
			f.Added, f.Binary = countLines(filepath.Join(root, f.Path))
		} else if c, ok := counts[f.Path]; ok {
			f.Added, f.Deleted, f.Binary = c.Added, c.Deleted, c.Binary
		}
	}
	sort.Slice(files, func(i, j int) bool { return files[i].Path < files[j].Path })
	return summary{Name: filepath.Base(root), Branch: branch(ctx, root), Files: files}, nil
}

// parseStatus reads `git status --porcelain=v1 -z`: entries of "XY path",
// a rename or copy followed by the entry of its original path.
func parseStatus(out []byte) []change {
	fields := strings.Split(string(out), "\x00")
	files := []change{}
	for i := 0; i < len(fields); i++ {
		entry := fields[i]
		if len(entry) < 4 {
			continue
		}
		xy := entry[:2]
		f := change{Path: entry[3:], Status: statusName(xy)}
		if strings.ContainsAny(xy, "RC") && i+1 < len(fields) {
			i++
			f.From = fields[i]
		}
		files = append(files, f)
	}
	return files
}

// statusName reads a porcelain XY code (index, work tree) as one status for
// the file against HEAD.
func statusName(xy string) string {
	x, y := xy[0], xy[1]
	switch {
	case xy == "??":
		return "untracked"
	case x == 'U' || y == 'U' || xy == "AA" || xy == "DD":
		return "conflicted"
	case x == 'R' || y == 'R':
		return "renamed"
	case x == 'C' || y == 'C':
		return "copied"
	case x == 'D' || y == 'D':
		return "deleted"
	case x == 'A':
		return "added"
	default:
		return "modified"
	}
}

// parseNumstat reads `git diff --numstat -z`, keyed by each file's current
// path: "added\tdeleted\tpath", or for a rename "added\tdeleted\t" followed by
// the old and new paths as entries of their own. A binary file counts "-".
func parseNumstat(out []byte) map[string]change {
	fields := strings.Split(string(out), "\x00")
	counts := map[string]change{}
	for i := 0; i < len(fields); i++ {
		parts := strings.SplitN(fields[i], "\t", 3)
		if len(parts) < 3 {
			continue
		}
		path := parts[2]
		if path == "" && i+2 < len(fields) {
			path = fields[i+2]
			i += 2
		}
		added, errA := strconv.Atoi(parts[0])
		deleted, errD := strconv.Atoi(parts[1])
		counts[path] = change{Added: added, Deleted: deleted, Binary: errA != nil || errD != nil}
	}
	return counts
}

// countLines counts an untracked file's lines, as git would show them added.
// A binary, oversized or unreadable file, or a folder (an untracked nested
// repository), reports no lines; a symlink is one line, its target.
func countLines(path string) (lines int, binary bool) {
	info, err := os.Lstat(path)
	if err != nil || info.IsDir() {
		return 0, false
	}
	if info.Mode()&os.ModeSymlink != 0 {
		return 1, false
	}
	if info.Size() > maxCountBytes {
		return 0, true
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return 0, false
	}
	// git's own test: a NUL in the first 8000 bytes makes a file binary.
	if bytes.IndexByte(data[:min(len(data), 8000)], 0) >= 0 {
		return 0, true
	}
	lines = bytes.Count(data, []byte{'\n'})
	if len(data) > 0 && data[len(data)-1] != '\n' {
		lines++
	}
	return lines, false
}

// diff returns the unified diff of one file of the repository holding `dir`
// against HEAD; `from` is its path in HEAD when it was renamed or copied. An
// untracked file diffs against nothing, so all its lines read as added.
func diff(ctx context.Context, dir, file, from string) (fileDiff, error) {
	// Only paths inside the repository: `--no-index` would diff any file.
	if !filepath.IsLocal(file) || (from != "" && !filepath.IsLocal(from)) {
		return fileDiff{}, errors.New("bad file path")
	}
	root, err := repoRoot(ctx, dir)
	if err != nil {
		return fileDiff{}, err
	}

	var out []byte
	if untracked(ctx, root, file) {
		out, err = git(ctx, root, "diff", "--no-index", "--no-color", "--no-ext-diff", "--", os.DevNull, file)
		// `--no-index` exits 1 when the files differ, which they always do here.
		var exit *exec.ExitError
		if errors.As(err, &exit) && exit.ExitCode() == 1 {
			err = nil
		}
	} else {
		args := []string{"diff", diffBase(ctx, root), "-M", "--no-color", "--no-ext-diff", "--"}
		if from != "" {
			args = append(args, from)
		}
		out, err = git(ctx, root, append(args, file)...)
	}
	if err != nil {
		return fileDiff{}, err
	}

	d := fileDiff{Path: file, From: from}
	if len(out) > maxDiffBytes {
		out = out[:maxDiffBytes]
		if cut := bytes.LastIndexByte(out, '\n'); cut >= 0 {
			out = out[:cut+1]
		}
		d.Truncated = true
	}
	d.Diff = string(out)
	return d, nil
}

// untracked reports whether `file` is on disk but unknown to git's index.
func untracked(ctx context.Context, root, file string) bool {
	out, err := git(ctx, root, "ls-files", "--", file)
	if err != nil || len(bytes.TrimSpace(out)) > 0 {
		return false
	}
	_, err = os.Lstat(filepath.Join(root, file))
	return err == nil
}
