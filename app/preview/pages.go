package main

import (
	"fmt"
	"html"
	"net/url"
	"os"
	"path"
	"path/filepath"
)

// pageFor builds the page that previews a file: a frame for the formats WebKit shows
// itself, and otherwise a shell whose `data-view` picks the frontend view that fills it
// (frontend/src/main.ts).
func pageFor(args map[string]string) string {
	filePath := args["file"]
	name := filepath.Base(filePath)
	k, err := kindOf(filePath)
	switch {
	case err != nil:
		return viewPage(name, "notice", noticeContent("Can\u2019t open "+name, err.Error()))
	case k == kindHTML || k == kindPDF:
		return framePage(name, urlUnderRoot(args))
	case k == kindMarkdown:
		article := fmt.Sprintf(`<article id="content" class="markdown-body" data-dir="%s"></article>`,
			html.EscapeString(folderUnderRoot(args)))
		return viewPage(name, "markdown", article)
	case k == kindImage:
		return viewPage(name, "image", `<main id="content" class="image-view"><img src="raw" alt=""></main>`)
	case k == kindVideo:
		return viewPage(name, "video", `<main id="content"></main>`)
	case k == kindAudio:
		return viewPage(name, "audio", `<main id="content"></main>`)
	case k == kindText:
		return viewPage(name, "code", `<main id="content"></main>`)
	default:
		size := ""
		if info, err := os.Stat(filePath); err == nil {
			size = formatSize(info.Size())
		}
		return viewPage(name, "notice", noticeContent(name, "Binary file \u00b7 "+size))
	}
}

// viewPage is the shell of a frontend view: the theme, the views' stylesheet and script,
// and `content`, the element the view fills (#content).
func viewPage(name, view, content string) string {
	return fmt.Sprintf(`<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>%s</title>
<link rel="stylesheet" href="deepscape://theme.css">
<link rel="stylesheet" href="deepscape://default.css">
<link rel="stylesheet" href="../static/preview.css">
</head>
<body data-view="%s" data-name="%s">
%s
<script src="../static/preview.js"></script>
</body>
</html>`, html.EscapeString(name), view, html.EscapeString(name), content)
}

// framePage shows the file in a frame — an HTML page as is, a PDF in WebKit's viewer — and
// on each change loads it again into a second frame, swapped in once loaded with the
// scroll position carried over, so a live reload doesn't flash. `src` is the file's URL.
func framePage(name, src string) string {
	return fmt.Sprintf(`<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>%s</title>
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body { width: 100vw; height: 100vh; overflow: hidden; background: transparent; }
iframe {
  position: absolute; top: 0; left: 0;
  width: 100%%; height: 100%%;
  border: none; background: transparent; color-scheme: normal;
}
.hidden { visibility: hidden; }
</style>
</head>
<body>
<iframe id="f0" src="%s"></iframe>
<iframe id="f1" class="hidden"></iframe>
<script>
(function() {
  var frames = [document.getElementById("f0"), document.getElementById("f1")];
  var src = frames[0].src;
  var active = 0;
  var loading = false;

  window.addEventListener('message', function(e) {
    // The tab's args changed: reload on them (see pluginkit.ArgsChanged).
    if (e.data && e.data.type === 'args') { location.replace('?' + e.data.query); return; }
    if (!(e.data && e.data.type === 'fetch')) return;
    if (loading) return;
    loading = true;
    var next = 1 - active;
    var nextFrame = frames[next];
    nextFrame.onload = function() {
      nextFrame.onload = null;
      try {
        // The body, rather than the root element, scrolls a page without a doctype.
        var oldScroller = frames[active].contentDocument.scrollingElement;
        var newScroller = nextFrame.contentDocument.scrollingElement;
        newScroller.scrollTop = oldScroller.scrollTop;
        newScroller.scrollLeft = oldScroller.scrollLeft;
      } catch(e) {}
      frames[active].classList.add("hidden");
      nextFrame.classList.remove("hidden");
      active = next;
      loading = false;
    };
    // Navigates even when the frame shows this URL already.
    nextFrame.src = src;
  });
})();
</script>
</body>
</html>`, html.EscapeString(name), html.EscapeString(src))
}

// urlUnderRoot is the URL of a tab's file at its place under the root (rootRoute), relative to
// the tab's page.
func urlUnderRoot(args map[string]string) string {
	u := url.URL{Path: rootRoute + path.Join(folderUnderRoot(args), filepath.Base(args["file"]))}
	return u.EscapedPath()
}

// folderUnderRoot is the folder of a tab's file under its root (rootOf), slash-separated and
// "" for the root itself: where a framed file's URL puts it (urlUnderRoot), and what a Markdown
// file's relative paths resolve from (frontend/src/markdown.ts).
func folderUnderRoot(args map[string]string) string {
	rel, err := filepath.Rel(rootOf(args), fileFolderOf(args))
	if err != nil || rel == "." {
		return ""
	}
	return filepath.ToSlash(rel)
}

func noticeContent(title, detail string) string {
	return fmt.Sprintf(`<main id="content" class="notice-view"><div><strong>%s</strong>%s</div></main>`,
		html.EscapeString(title), html.EscapeString(detail))
}

// formatSize spells a size in the decimal units Finder uses: 1 KB is 1000 bytes.
func formatSize(n int64) string {
	switch {
	case n < 1000:
		return fmt.Sprintf("%d bytes", n)
	case n < 1000_000:
		return fmt.Sprintf("%.0f KB", float64(n)/1000)
	case n < 1000_000_000:
		return fmt.Sprintf("%.1f MB", float64(n)/1000_000)
	default:
		return fmt.Sprintf("%.1f GB", float64(n)/1000_000_000)
	}
}
