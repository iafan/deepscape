# Vim-like Navigation

Browser extensions such as Vimium let you use the web without a mouse: press a key, every link on
the page gets a short label, and typing a label clicks that link. Deepscape has this built in, as
**letter hints**, and its leader key commands switch tabs and panes from the keyboard as well.

## Letter hints

Hints start from the leader key (shown as <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16">, ⌥ Esc by default — see [Spatial keyboard navigation
and resizing](../layouts/keyboard-navigation.md)). For example, to follow a link:

1. Hold **⌥** and press **Esc**, then **N**. Every link, button and other clickable element on
   screen gets a label of one or two letters.
2. Still holding ⌥, type the label of the link you want.
3. The link opens, just as if you had clicked it.

Some details:

- A one-letter label activates on its letter, a two-letter label on its second letter. Labels that
  no longer match fade as you type, and **Backspace** removes the last letter you typed.
- A text field is focused rather than clicked, with the caret at the end, so you can start typing.
- **Hold ⇧** while typing a link’s last letter to open it in a new tab instead.
- Activating a target returns you to command mode, so you can press **N** again for the next one.
- **N** again dismisses the hints without activating anything. Releasing the leader modifier or
  pressing **Esc** leaves command mode, as always.

Hints cover anything that behaves like a control: links, buttons, form fields, elements with a
click handler or a button, link or menu role, and anything the page styles with a pointer cursor —
which catches buttons built from plain `<div>`s. Controls inside embedded frames are included.
Scrolling hides the hints while you move and relabels what’s visible once you stop.

### In a terminal

The same keys label the links in a terminal: web addresses, file paths and the hyperlinks programs
print. Typing a label opens the link just as ⌘-click would — a web page in a new browser tab, a
file or folder in its default app. **Hold ⇧** on the last letter to copy the link’s address (or the
file’s full path) instead.

A relative path is looked up from the shell’s current folder, and only paths that name an
existing file or folder get a label. A path followed by a line number (`main.swift:12`) opens the
file, and so does a path that ends a sentence (`see ~/notes.txt.`). Hints work in full-screen
programs that capture the mouse, too. Scrolling, new output or resizing the pane hides the hints
and relabels once the screen settles.

Turn the feature off with **Settings → Navigation → Keyboard hint navigation**; in a browser tab the
change applies to pages loaded afterwards, in a terminal right away.

## Moving around without the mouse

| Keys | Action |
|---|---|
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ] / <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> [ (or <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Tab / <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⇧Tab) | Next / previous tab |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ← → ↑ ↓ | Focus the pane or window in that direction |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⌫ | Back to the previously focused tab |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> / | The browser’s context menu at the pointer (at the page’s center when the pointer is outside it), even on a page that draws its own |

## The Tab key

By default, **Tab** in a browser tab visits only form fields, and **⌥Tab** reaches links and
buttons as well — as in Safari. Turn on **Settings → Browser → Press Tab to highlight each item**
to make Tab visit everything, as in Chrome.

Tab and ⇧Tab also stay inside the tab: past the page’s last item, focus moves to the URL bar (when
it’s shown) and then wraps back to the start of the page. Turn off **Settings → Browser → Keep
Tab inside the browser tab** to let Tab move on to the next control in the window instead.

## Remapping

The leader keys, including **N** for hints, come from a keymap you can replace — see [Common
keyboard shortcuts](../look/keyboard-shortcuts.md).

Next: [Browser Keyboard Shortcuts](keyboard-shortcuts.md)
