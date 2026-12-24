package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
)

// checkPath refuses a relative path, which has nothing to be relative to: the
// app's working directory is undefined, and Deepscape resolves a config's paths.
func checkPath(path string) error {
	if !filepath.IsAbs(path) {
		return fmt.Errorf("the tab’s File setting must be a full path, not “%s”", path)
	}
	return nil
}

// readVersion reads a file along with its version: a hash of the contents,
// or "" for a file that doesn't exist.
func readVersion(path string) (data []byte, version string, err error) {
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

// writeFile replaces a file through a temporary one beside it, so a crash
// mid-write can't leave it half written, and nothing that watches it sees half
// of it. A file that exists keeps its permissions, and a symlink stays one: the
// file it points to is replaced. Missing folders are created.
func writeFile(path string, data []byte, perm os.FileMode) error {
	if real, err := filepath.EvalSymlinks(path); err == nil {
		path = real
	}
	if info, err := os.Stat(path); err == nil {
		perm = info.Mode().Perm()
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".ds-draw-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(data)
	if err == nil {
		err = tmp.Chmod(perm)
	}
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}
