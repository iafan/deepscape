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
