package main

import (
	"bytes"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// kind is how a file is previewed.
type kind int

const (
	kindMarkdown kind = iota // rendered by the frontend's Markdown view
	kindHTML                 // shown as is, in a frame
	kindPDF                  // shown by WebKit's PDF viewer, in a frame
	kindImage                // shown fitted to the pane
	kindVideo                // played, fitted to the pane
	kindAudio                // played
	kindText                 // shown as source, highlighted by its extension
	kindBinary               // nothing to show but its size
)

// imageExts are the image formats WebKit on macOS draws.
var imageExts = map[string]bool{
	".png": true, ".jpg": true, ".jpeg": true, ".gif": true, ".webp": true, ".svg": true,
	".bmp": true, ".ico": true, ".tif": true, ".tiff": true, ".heic": true, ".avif": true,
	".heif": true, ".jxl": true, ".apng": true, ".jfif": true,
}

// videoExts and audioExts are the formats WebKit on macOS plays. A container it knows can
// still hold a codec it doesn't, which only the player finds out (frontend/src/media.ts).
var videoExts = map[string]bool{
	".mp4": true, ".m4v": true, ".mov": true, ".webm": true,
}

var audioExts = map[string]bool{
	".mp3": true, ".m4a": true, ".aac": true, ".wav": true, ".flac": true, ".aif": true,
	".aiff": true, ".ogg": true, ".oga": true, ".opus": true, ".weba": true,
}

// kindOf tells how to preview a file: by its extension when that names a format the
// preview renders, else by its content — text unless its start holds a NUL byte, which
// text in any encoding the source view can show never does.
func kindOf(path string) (kind, error) {
	ext := strings.ToLower(filepath.Ext(path))
	switch {
	case ext == ".md":
		return kindMarkdown, nil
	case ext == ".html" || ext == ".htm":
		return kindHTML, nil
	case ext == ".pdf":
		return kindPDF, nil
	case imageExts[ext]:
		return kindImage, nil
	case videoExts[ext]:
		return kindVideo, nil
	case audioExts[ext]:
		return kindAudio, nil
	}
	f, err := os.Open(path)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	head := make([]byte, 8000)
	n, err := io.ReadFull(f, head)
	if err != nil && err != io.EOF && err != io.ErrUnexpectedEOF {
		return 0, err
	}
	if bytes.IndexByte(head[:n], 0) >= 0 {
		return kindBinary, nil
	}
	return kindText, nil
}
