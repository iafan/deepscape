# Browser Configuration Options

Browser options live in a few places, depending on what they affect.

## Settings (⌘,)

App-wide options are in **Settings**; type in its search field to find one. The browser’s are
mostly under:

- **Browsing** — ad blocking, unwrapping tracking links, link addresses on hover, how the Tab key
  moves through a page, keyboard hint navigation, and opening app links (such as Slack or Zoom
  links) silently.
- **Notifications** — whether web notifications reach macOS Notification Center, and whether a
  tab you’re looking at may notify.
- **Memory** — suspending background tabs when memory runs low, and the per-tab memory limit
  (see [Memory-based alerts and suspension](../technical/memory.md)).
- **Theme** and the **Colors** and **Typography** sections — the light or dark style pages see,
  and the colors Find uses for matches.

## Per tab

Right-click a tab:

- **Edit…** — its starting URL, title and auto-open (see [Pinned tabs](pinned-tabs.md)).
- **Style** — Light, Dark or Inherit, which pages see as their preferred color scheme (see
  [Mixed light and dark themes](../look/mixed-light-and-dark.md)).
- **Show URL Bar / Hide URL Bar** — the tab’s address bar.

## Per site

Deepscape keeps a small amount of per-site state in `~/.deepscape/data.db3`: your answers to
sites asking to show notifications, and sites found to work only over http (see [Browser history
and permissions](../storage/history-and-permissions.md)).

## Opening app links silently

Some web links exist only to bounce you to an app: they load a throwaway page that then asks to
open, say, Slack or Zoom. List their address patterns in **Settings → Browsing → Open app links
silently**, one per line, and Deepscape loads a matching link off-screen first. If it hands off to
an app, the app opens directly, with no page and no prompt. A matching link that doesn’t hand off
opens as a normal tab — after **Redirect wait time** (3 seconds by default), or right away once it
reaches an address listed in **Stop waiting when the URL contains**.

Next: [Vim-like Navigation](vim-like-navigation.md)
