# Working in a Browser

Any Deepscape tab can be a browser tab. Browser tabs run on WebKit, the engine behind Safari, so
pages look and behave as they do there. Deepscape adds a few web APIs that WebKit leaves out when
embedded in an app (see [Deepscape-specific browser extensions](../apps/browser-extensions.md)).

To open a browser tab, press **⌘T** for a new tab and then **B**. To open a new window with a
browser tab, press **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> B** — the leader key (⌥ Esc by default) followed by B; see [Spatial keyboard
navigation and resizing](../layouts/keyboard-navigation.md) for how the leader key works.

## In this section

- [Pinned tabs with pre-configured URLs](pinned-tabs.md) — tabs with a starting URL, a Home
  button, and opening on demand.
- [Privacy mode](privacy-mode.md) — a separate browsing session that isn’t written to disk.
- [Built-in ad blocking](ad-blocking.md) — uBlock Origin and EasyList filter lists, natively.
- [Configuration options](configuration.md) — where browser settings live.
- [Vim-like navigation](vim-like-navigation.md) — clicking with letter hints, and the Tab key.
- [Keyboard shortcuts](keyboard-shortcuts.md) — browser and address bar shortcuts.

## The address bar

A browser tab shows an address bar above the page when you need one: in a new tab, so you can type
where to go, and whenever the page is somewhere other than the tab’s starting URL. A pinned tab
showing its own page hides the bar to leave room for the page (see [Pinned tabs](pinned-tabs.md)).
You can always show or hide it yourself: right-click the tab and choose **Show URL Bar** or **Hide
URL Bar**.

The bar has back, forward and reload buttons and the address field. A tab with a starting URL also
gets a **Home** button (see [Pinned tabs](pinned-tabs.md)). Option-click reload to reload without
the cache.

Type an address or a search and press Return. Text that isn’t an address is searched with
DuckDuckGo, or the engine set in **Settings → Browser → Search engine**: the address the search
text is added to the end of, such as `https://www.google.com/search?q=`. Addresses without a
scheme open over https — except `localhost` and IP addresses, which open over http, since local
development servers rarely use TLS.

A site whose certificate can’t be verified — self-signed, expired, or issued for another name, as
on many routers and home servers — shows an error with **Continue Anyway**. Choosing it trusts that
exact certificate for that address until Deepscape quits; if the site later presents a different
certificate, the error comes back.

A page that fails to load — the site can’t be reached, or the request timed out — shows an error
with **Reload**; double-click anywhere on it to reload. A load that’s still waiting on a blank tab
shows *Still connecting…* with **Retry**, which a double-click runs too. Continue Anyway is never
chosen by a double-click.

As you type, the bar suggests pages you’ve visited before. Several words in any order each match
the start of any part of a page’s address or title, and the pages you visit most rise to the top.
Use ↑ and ↓ to pick one — the bar shows its address while the list stays matched to what you
typed — and Return to go there. Moving back above the list, or pressing Esc, brings back your
text; editing a suggestion’s address makes it your new search. With nothing highlighted, Esc
puts the current address back. Moving the cursor (← →, or ↑ ↓ with ⇧, ⌘ or ⌥) or clicking in the
text closes the suggestions, so ↑ and ↓ work on the text again.
Forward-delete (fn-Delete) on a suggestion you’ve moved to with ↑ or ↓ forgets that page.

History counts only pages you go to yourself — by typing, picking a suggestion, following a link
or submitting a form. Redirects, restored tabs and tabs opened from a layout aren’t recorded, and
nothing is recorded in a privacy window.

## Secure connections

A plain `http://` address is tried over https first and quietly falls back to http when the
site doesn’t offer it. Sites found to be http-only are remembered for a while, so they don’t pay
the wait again.

## Links

- A link that asks for a new tab opens next to the current one. **⌘-click** or **middle-click**
  opens it in a background tab instead. Its page loads when you first select the tab, or at once with
  **Settings → Browser → Load background tabs right away** (off by default).
- **Open Link in New Window** on a link’s context menu opens it in a new window.
- A pop-up that asks for a size of its own — a sign-in dialog, for instance — opens as its own
  window without a tab bar, still connected to the page that opened it.
- A link to another app (a meeting, a chat channel, an email address) asks before handing off,
  naming the link and offering **Open** or **Cancel**.

Some services wrap every outgoing link in a redirector that records the click.
**Settings → Browser → Unwrap tracking URLs** (on by default) goes straight to the real
destination for known wrappers, such as Google’s `google.com/url?q=…` links.

## Opening files

Drag a file from Finder or the desktop onto a browser tab to see it in a new tab next to that one.
The same works on a tab type selector, on an error page, and on a tab bar, where the new tab lands
at the spot you dropped it. Dropping several files opens one tab for each.

When the page itself accepts files — an upload area, a file field, an editor — the drop goes to
the page and no tab opens.

## Link previews

Pointing at a link shows its address in a small bar at the bottom-left of the pane, like the status
bar in other browsers. Turn this off with **Settings → Browser → Show link address on hover**.

## Making Deepscape your browser

**Deepscape → Register as Default Browser…** asks macOS to make Deepscape the default for web
links. Links from other apps then open as a new tab in the front Deepscape window on the current
Space, which comes to the front, or in a new window if none is open there. The `ds <url>`
command does the same from the command line.

## Find, print, downloads and permissions

- **Find** (⌘F, then ⌘G and ⌘⇧G) highlights every match on the page in the theme’s match colors.
- **Print** (⌘P) renders the page to a PDF in `~/Downloads` and opens it in a new window.
- **Downloads** ask where to save each file.
- Sites that use **HTTP authentication** show a sign-in form over the page.
- **Camera and microphone** requests are allowed for every site; macOS still asks once for
  Deepscape itself. Tabs on a call show an activity icon and keep the screen awake.
- **Notifications** ask for your consent per site; see [Deepscape-specific browser extensions](../apps/browser-extensions.md).

Next: [Pinned Tabs with Pre-configured URLs](pinned-tabs.md)
