# Pinned Tabs with Pre-configured URLs

A browser tab can be given a **starting URL** — the page it belongs to, such as your mail,
a dashboard or a project’s docs. Such a tab behaves like a pinned tab: it always knows its home,
and it’s protected from being closed by accident.

## Setting one up

Double-click the tab, or right-click it and choose **Edit…**:

- **Initial URL** — the tab’s starting URL. **Use current URL** fills in the address the tab is
  showing now, so you can browse to the right page first and then pin it.
- **Title** — a fixed label for the tab. Leave it empty to follow the page’s title; **Use current
  title** fills in the page’s current title.
- **Auto-open** — whether the page loads as soon as the tab opens (see below).

Tabs with starting URLs can also come from a layout file or project configuration (the
`initialUrl` field — see [Session / layout config file format](../technical/config-file-format.md)).

Changing only the title leaves the page as it is. Changing the initial URL loads the new one.

## How a pinned tab behaves

- **No close button.** A tab with a starting URL (or a title you gave it) shows no ✕ on hover, so
  a stray click can’t dismiss it. **Close Tab** on its menu still closes it.
- **Home.** The URL bar shows a **Home** button (a house) that takes the tab back to its starting
  URL. It’s dimmed while the tab is already there.
- **The URL bar appears when you wander off.** If the page ends up somewhere other than its
  starting URL — after a sign-in redirect, say — the URL bar appears on its own, so you can see
  where you are. Hide it again from the tab menu.
- **It reopens at its starting URL.** After a relaunch, a pinned tab opens its starting URL rather
  than wherever you last were. A tab without one reopens at the page it was last showing.

## Opening on demand

With **Auto-open** off (the default), a pinned tab doesn’t load its page until you need it: it
shows a card with the address and an **Enter** badge. Click the card, double-click anywhere on
the pane, or press **Enter** while the pane is focused to load the page. Pages that haven’t been
opened don’t start a web process, so restoring a session with many pinned tabs uses less memory.

Turn **Auto-open** on for tabs that should be live right away, such as a dashboard you watch.
Turning it off on a tab that’s already loaded leaves the page open.

Next: [Privacy Mode](privacy-mode.md)
