# Built-in Ad Blocking

Deepscape blocks ads and trackers in browser tabs natively, using the same filter lists as
uBlock Origin and EasyList. Blocking runs inside WebKit, so blocked requests never load, and
there’s nothing to set up per site. It applies to browser tabs only — terminals and plugin apps
are never filtered.

## Installing filter lists

A filter list is a text file of rules saying what to block, maintained by projects such as uBlock
Origin and EasyList. Deepscape reads filter lists from a folder, and ships with none, so blocking
starts once you add some:

```sh
mkdir -p ~/.deepscape/adblock-rules
cd ~/.deepscape/adblock-rules
curl -o easylist.txt https://ublockorigin.github.io/uAssets/thirdparties/easylist.txt
curl -o ublock-filters.txt https://ublockorigin.github.io/uAssets/filters/filters.min.txt
```

Every `.txt` file in `~/.deepscape/adblock-rules/` is loaded and merged. These lists make a good
start:

| File | Source |
|---|---|
| `ublock-filters.txt` | `https://ublockorigin.github.io/uAssets/filters/filters.min.txt` |
| `ublock-privacy.txt` | `https://ublockorigin.github.io/uAssets/filters/privacy.min.txt` |
| `ublock-badware.txt` | `https://ublockorigin.github.io/uAssets/filters/badware.min.txt` |
| `easylist.txt` | `https://ublockorigin.github.io/uAssets/thirdparties/easylist.txt` |
| `easyprivacy.txt` | `https://ublockorigin.github.io/uAssets/thirdparties/easyprivacy.txt` |

Use uBlock Origin’s built `.min.txt` lists, not the raw `filters.txt` files from its repository.
The raw files pull most of their rules in through `!#include` lines, which Deepscape doesn’t
follow, so most of the list would be missing.

To add rules of your own — to hide something the public lists miss, or to unbreak a site — put
them in a file of your own in the same folder, such as `local.txt`. It’s loaded like any other
list, and refreshing the downloaded lists leaves it alone. For example, to hide an empty ad
slot on one site:

```
example.com##.sponsored-slot
```

An exception rule turns off another list’s rules on one site:
`@@||cdn.example.net^$domain=example.com` lets a blocked request through, `example.com#@#.banner`
shows a hidden element, and `example.com#@#+js()` turns off every scriptlet.

The first time Deepscape sees a set of lists it compiles them, using several cores at once,
which takes a few seconds for large lists and shows a small progress overlay. Browser tabs wait
for it before loading a page, so no page loads unblocked in the meantime. The result is cached
and reused on later launches while the lists stay the same. Changes to the folder are picked up
while Deepscape runs, and open tabs update their rules. With the folder missing or empty, ad
blocking is off.

Deepscape adds a short list of its own to the ones you install, for sites the public lists
can’t handle in WebKit. It applies only while the folder holds at least one list.

## Turning it on and off

**Settings → Browser → Block ads and trackers** (on by default) switches blocking for every
browser tab. Changing it doesn’t reload your tabs: each open tab shows a small notice offering
**Reload**, which you can also dismiss. Any reload applies the new setting to that tab, and new
pages always use the current one.

## What it blocks

- **Network requests** matching the lists’ address rules, with their `$` options and `@@`
  exceptions.
- **Page elements** hidden by element-hiding rules (`##.ad-banner`), generic or per site.
- **Procedural hiding** — rules such as `:has-text()`, `:upward()` and `:remove()` that plain CSS
  can’t express — and `#$#` style rules.
- **Scriptlets** (`##+js(…)`) — the uBlock Origin scriptlets that matter most against
  anti-adblock walls and injected ads, such as `set-constant`, `abort-on-property-read`,
  `prevent-fetch`, `json-prune`, `xml-prune` and `prevent-window-open`. An exception such as
  `example.com#@#+js(set-constant, adblock, true)` keeps that scriptlet off a site, and
  `example.com#@#+js()` keeps every scriptlet off it.
- **Address rewrites** — `$removeparam` and `$uritransform` rules for requests a page makes from
  script (`$xhr`), which drop a parameter or rewrite part of an address before it’s sent.
- **Prime Video ads**, through Deepscape’s own list. Prime Video builds its ads into the video
  stream it sends to WebKit, so they can’t be removed before playback; Deepscape skips each ad
  break as playback reaches it and hides the player’s “Ad” label.

Rules Deepscape can’t apply — network options WebKit has no equivalent for, such as `$redirect`
or `$csp`, address rewrites of page loads and other non-`$xhr` requests, and scriptlets outside
the supported set — are skipped without breaking the rest of the list. Each compile logs a
summary of what was converted and skipped to the session log.

Element-hiding and scriptlet rule changes reach a tab on its next page load; network rules
refresh live.

Next: [Browser Configuration Options](configuration.md)
