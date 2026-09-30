---
website-description: Windows, tabs, split panes, menus, and saving and restoring layouts.
---

# User Interface

Deepscape is a project-oriented browser for focused work. It is not intended for general-purpose web browsing. The UI is minimalistic, with the ability to completely hide all chrome and show only the content window. Example uses:

- Dashboards and web apps you want to keep visible on your desktop.
- Browsing project-related documentation.
- Previewing apps and sites you are building together with your AI agent.
- Thematic activity such as watching videos across different streaming providers.

I created this tool initially because my favorite browser, Helium, does not support DRM-protected content — streaming services simply don't work there. So Deepscape started as a minimalistic browser that lets me watch Netflix. But it quickly evolved into a general-purpose preconfigurable browser that still works great for the original use case.

## Window

When the app launches, it opens a single window with a blank page showing the Deepscape logo. The window uses a dark color scheme.

You can open additional windows using the `ds` command-line tool (see [Command Line Interface](command-line-interface.md)), or with **⌘N** (New Window).

### Privacy windows

Press **⌘⇧N** (or **File → New Privacy Window**) to open a *privacy window*. Its browser tabs share a single ephemeral session that keeps nothing on disk — no cookies, `localStorage`, cache, or saved credentials — and is isolated from your normal browsing. All privacy windows share that one session while the app runs, so a login you make in one privacy tab carries to another, and everything is discarded when Deepscape quits. Privacy windows aren't restored on the next launch.

The new-tab chooser in a privacy window shows a **"You are in privacy mode."** marker above the Browser / Terminal buttons. Terminal tabs behave exactly as they do in a normal window.

### Dock icon behavior

Clicking the Deepscape dock icon when the app is already running:

- If there are Deepscape windows visible on the current desktop, they are brought to the front.
- If there are no Deepscape windows on the current desktop, a new window is created.

**Multiple desktops tip:** By default, macOS switches spaces on other monitors to show an app's existing windows when you click its dock icon. To prevent this, go to **System Settings → Desktop & Dock → Mission Control** and turn off **"When switching to an application, switch to a Space with open windows for the application"**.

## Tabs

Tabs appear as a segmented control in the toolbar. Click a segment to switch between tabs.

A new window (or a newly split pane) starts with a single **New Tab** that shows a Browser / Terminal chooser. By default, closing the last **content** tab closes the window (or, in a split, collapses the pane). Turn on **Settings › Tab Management › Keep the window open on last tab close** to instead drop back to a fresh New Tab rather than leaving the group empty; closing that New Tab — the last tab — then closes the window. So with it on, repeated closes wind down naturally: content tab → New Tab → window closed.

### Adding a tab

Right-click the toolbar area and select **Add tab...** from the context menu. A sheet appears with two fields:

- **URL** — the address to load (e.g. `example.com`). The `https://` prefix is added automatically if omitted.
- **Title** — the label shown in the tab bar. If left empty, it defaults to the hostname.

Press **Enter** to confirm or **Escape** to cancel. Pressing Escape on an empty field dismisses the sheet.

### Editing a tab

Right-click the toolbar area and select **Edit current tab...** to change the active tab. Browser tabs let you edit both the URL and the title; terminal and split-layout tabs edit the title only. Typing a title makes it stick; clearing it hands the label back to the browser, which then tracks the page title (long titles are trimmed to 30 characters in the tab, with the full title on hover).

### Browser URL bar

Right-click a browser tab and choose **Show URL Bar** to reveal an in-content address bar above the page — back, forward, and reload buttons plus an editable address field that tracks the current URL as you navigate. Type a URL (or a search term) and press Return to go there in place. Choose **Hide URL Bar** from the same menu to tuck it away again. The toggle is per-tab and resets to hidden when Deepscape relaunches.

With the bar shown, Tab and Shift-Tab cycle between the address field and the page, so keyboard focus stays within the tab (see **Keep Tab inside the browser tab** in [Settings](ui-settings-window.md)).

A tab a page opened by name (see [Named Targets](webapi/named-targets.md)) follows that page's links to the name. Right-click it and choose **Unlink from Opener** to keep it as an ordinary tab.

#### Predictive history

As you type in the address field, a popup suggests places you've been before, matched against the site's domain, URL, and page title. You can type several words in any order, and each can be the start of any part of the address. Suggestions are ranked by how often you've visited them, so a frequently used site surfaces from a single letter — type `y` and `youtube.com` leads the list once it's your most-visited `y…` site. The popup stays hidden until you type; an empty field shows nothing. Use ↑/↓ to move through the list and Return to open the highlighted suggestion (or press Return with nothing highlighted to go to exactly what you typed); Esc discards what you typed — the field reverts to the current page’s address, selected so you can start over — and closes the popup. Clicking a row opens it. Forward-delete (fn+Delete) on a highlighted suggestion forgets that entry from history.

History is kept in `~/.deepscape/data.db3` (created automatically) and records the URL, last known page title, when it was first and last visited, and a visit count. History records only pages you navigate to explicitly — a web page (`http`/`https`) or local file (`file://`) you go to from the address bar, the Home button, a suggestion, a link, or a form submission (a redirect records where it lands). Pages that open on their own aren't counted: automatic redirects, tabs restored from your last session, and workspace-configured tabs — nor are search-result pages. The database is updated in the background a few minutes after changes and once more at quit.

### Links that open new tabs or windows

When a page opens a link in a new tab or window, Deepscape follows what the page asked for:

- A link that opens in a new tab (a `target="_blank"` link, or a script `window.open` with no size) lands as a new tab next to the current one and becomes active.
- **Middle-click** or **⌘-click** a link to open it in a new **background** tab (added next to the current tab without switching to it).
- **Right-click a link → Open Link in New Window** opens it in a new browser window (not a tab), inheriting the current window's session (a privacy window's link opens in a privacy window).
- A script popup that requests a specific size — sign-in dialogs such as "Continue with Google" — opens as its own window, sized to the request and centered on screen. It keeps its connection back to the page that opened it, so completing the sign-in updates the original tab, and the popup closes itself when it's done.

### Links that open another app

Some links don't point at a web page but at another application — a `zoommtg://` Zoom meeting, a `slack://` channel, a `mailto:` address, an `msteams://` call, and so on. When you click one, Deepscape asks first: a dialog names the link and offers **Open** or **Cancel**. Choosing **Open** hands the link to macOS, which launches the matching app; **Cancel** does nothing. Nothing is remembered — you're asked each time — so a page can't silently launch another app behind your back.

### Removing a tab

Right-click the toolbar area and select **Close current tab**, or press **⌘W**, to close the active tab. Closing the last content tab drops back to a fresh New Tab; closing that New Tab closes the window. **Close Tab** is always available.

Ad-hoc tabs also carry an inline **close (✕) button** at their trailing edge — the blank New Tab chooser, a Browser opened with no initial URL, or a Terminal started with no initial command. The ✕ appears when you hover the tab and stays visible while the tab is active; clicking it closes the tab. Tabs seeded with an initial URL or command (from a config or the Add-tab / Edit dialog) show no ✕, so a configured tab can't be dismissed by a stray click.

### Moving a tab

**Drag a tab** by its segment to move it, keeping its live content intact — a browser keeps its page and scroll position, a terminal keeps its running shell, a plugin keeps its instance:

- **Reorder** within the same strip by dropping it at a new spot (an insertion line shows where it will land).
- **Move to another group or window** by dropping it onto that strip's tabs.
- **Detach into a new window** by dropping it in empty space (anywhere off a tab strip). Moving a window's last tab away closes the now-empty window.

The same moves are available without dragging from a tab's right-click menu: **Detach** (new window) and **Move to ▸** (pick any group in any window).

## Context Menu

Right-click the title-bar area to open the window's context menu:

- **Always on top** — keep the window above all other windows.
- **Hide traffic lights / Show traffic lights** — toggle the close, minimize, and zoom buttons.
- **Style** — set the window's theme: **Inherit** (follow the global setting; terminals still use their own default terminal theme), **Light**, or **Dark**. A Light/Dark choice themes everything in the window — content and terminals included — unless a tab or nested tab overrides its own style.
- **Current group** — actions for the focused group: New Tab, Toolbar size, Hide/Show toolbar, and Split Horizontally / Split Vertically / Wrap in Group / Close Group. (These act on whichever group is focused; each group also has the same actions in its own tab-bar menu — see [Split Panes](#split-panes).)
- **Current tab** — the focused group's active tab actions: Reload, Edit, Style, Split Horizontally / Split Vertically / Wrap in Group / Unwrap Group (see [Splitting inside a tab](#splitting-inside-a-tab)), and Close.

When the toolbar is hidden, the context menu also lists the focused pane's tabs at the top so you can switch between them.

## Split Panes

A window's content can be tiled into multiple **panes**, split horizontally (side
by side) or vertically (stacked), nested to any depth. Each leaf pane is a
**group** — a self-contained mini-window with its own tab bar and its own set of
tabs, and any content — browser, terminal, or plugin app — can go in any group.
Think of it as laying out several independent Deepscape windows inside one window.

Splits can be defined up front in a config file (see the
[`split`](configuration-files.md#split) field) or created interactively.

### The group menu

Right-click a group's tab bar to open that group's own context menu. Every entry acts
on that group alone, so a group behaves like an independent window:

- **New Tab** — add a tab to this group.
- **Toolbar size** — set this group's tab-bar height.
- **Hide toolbar / Show toolbar** — toggle this group's tab bar. Disabled while the group holds two or more tabs, since hiding the bar would leave no way to see or switch between them.
- **Current tab** — the active tab's actions (Reload, Edit, Style, Split Horizontally / Split Vertically, Wrap in Group, Unwrap Group, Close).
- **Split Horizontally** — divide this group into two side-by-side groups.
- **Split Vertically** — divide it into two stacked groups.
- **Wrap in Group** — enclose this whole group inside a new outer group that holds it as a single tab, so you can add sibling tabs at the enclosing level.
- **Close Group** — close this group; its space flows to its neighbors.

When a group's tab bar is hidden, its menu also lists that group's tabs at the top so
you can switch between them. (In a window with no splits, these same controls live
in the window's title-bar context menu.)

A newly created group starts with a single New Tab showing a Browser / Terminal chooser. There are
also leader-key shortcuts for splitting and closing — see
[Keyboard Shortcuts](keyboard-shortcuts.md).

### Splitting inside a tab

The group menu's **Split Horizontally / Split Vertically** subdivide the whole group,
adding a new group *beside* the current one — the new group gets its own tab bar, and
you end up with two side-by-side groups.

Sometimes you instead want the split to live *inside a single tab*, so each tab
holds its own layout and switching tabs switches the whole arrangement. For that,
use **Split Horizontally / Split Vertically** on the **tab's** context menu
(right-click the tab itself, or the **Current tab** submenu). The tab's current
content moves — live, without reloading — into the first sub-group, and a new blank
sub-group opens beside it. Each sub-group is a full group with its own tab bar, so you
can keep splitting, add tabs, or split a sub-group's tab again, nesting to any depth.

The tab menu's **Wrap in Group** does the same wrapping without a split: the tab's
content moves — live — into a nested group holding just that one tab (titled *Group*),
giving the tab its own inner tab bar so you can add more tabs inside it. It's the
tab-level twin of the group menu's **Wrap in Group**, which wraps a whole group instead.

**Unwrap Group** is the reverse of the group menu's **Wrap in Group**: when a group
holds a single tab whose content is itself a split or group, unwrapping replaces the
enclosing group with that content, removing the redundant level. It appears on the
tab's menu only in that case — a lone plain-content tab has nothing to promote, and a
group with several tabs has no single content to take its place.

Closing sub-groups (via **Close Group**) collapses the layout back; when a split tab
is reduced to a single sub-group holding one tab, it folds back into an ordinary
single-content tab. In-tab splits are a runtime arrangement and are not written back
to the config file.

### Resizing panes

Drag the divider between two panes to resize them. Hover shows a highlighted line;
resizing is live and is **not** written back to the config file.

### Navigating panes

For keyboard navigation, every pane behaves like an independent window. The leader
arrow keys, cycling (`[` / `]`), and toggle-to-previous move across the grid of
panes spanning all your windows as if each pane were its own window. While
navigating, the active pane is outlined. Clicking anywhere in a pane also makes it
active, and so does keyboard focus moving into it — for example, pressing Tab past
the last item on a page when **Keep Tab inside the browser tab** is off. A page in a
background pane can't take focus on its own: one that focuses a field as it loads (like
the Settings search box) waits until you switch to its pane, and the field is focused then.

## Hidden Toolbar Mode

When the toolbar is hidden, the web content fills the entire window. You can still:

- **Drag the window** by grabbing it near the top edge — the strip highlights along its top edge on hover.
- **Expand the window** to fill its display by double-clicking near the top edge; double-click again to return it to its previous size. Dragging an expanded window also returns it to its previous size as soon as you pull it away, and the window keeps it wherever you drop it — double-click there to fill that display instead.
- **Access the context menu** by right-clicking near the top edge of the window.

## Keeping the Screen Awake

Like a regular browser, Deepscape stops the display from sleeping (and the screensaver
and lock from kicking in) while a tab is doing something you're actively watching:

- **A video call** — whenever a tab has the microphone or camera live, the screen stays
  awake for the whole call, even if you switch to another tab or app. (A page's own
  `navigator.wakeLock`, which some sites use, is released by WebKit the moment its tab is
  hidden, so this covers the case where you tab away mid-call.)
- **Playing video** — while a visible tab is playing unmuted video (handled by WebKit, as in
  Safari; a looping clip doesn't count, since that's usually decorative).

The screen is allowed to sleep normally again as soon as the call ends or the video is
paused or muted.

## Tab Activity Icons

A tab shows small icons for what its page is currently doing with media, so you can tell at
a glance which tab is on a call or making sound:

- **Microphone** — the tab is capturing the mic.
- **Camera** — the tab is capturing the camera.
- **Audio** — the tab is playing sound.

The microphone and camera icons are the same live capture state that keeps the screen awake
during a call (above); the audio icon is informational only and doesn't affect sleep. A
group or split tab shows the combined icons of everything nested inside it, so a collapsed
group still reveals that one of its hidden tabs is on a call or playing audio. The icons
apply to plugin/app surfaces as well as browser tabs.

## Suspending Tabs to Save Memory

Every browser and app tab runs its page in its own process, which keeps its memory for as long
as the tab is open. Three tab-menu actions differ in whether that memory is given back:

- **Reload** (⌘R) re-loads the page in the same process. It does not free memory.
- **Recycle** (⌘⌃R, or hold Control on the tab menu's Reload) replaces the page's process with a
  fresh one and puts you back where you were — same scroll position, form fields, and back/forward
  history. Use it when a long-running page has grown large.
- **Suspend Tab** (hold Control on the tab menu's Close Tab) shuts the page's process down and
  leaves the tab showing a card with its address. Press Enter or click the card to bring the page
  back where it left off. An app tab starts its page afresh with its current settings.

A tab that is using the microphone or camera is never recycled or suspended, so a call can't be
dropped by accident.

### Automatic suspension

Deepscape also suspends tabs on its own, so one heavy session can't exhaust the Mac's memory. It
only ever suspends a tab that isn't on screen, hasn't been for at least a minute, and isn't using
the microphone or camera or playing sound. A tab suspended this way says why on its card.

- **When memory runs critically low**, Deepscape suspends the largest such tabs one at a time until
  macOS reports that memory has recovered.
- **When a tab grows past the per-tab memory limit** (5 GB by default), it is suspended once it's
  off screen. If you're looking at it, you get a notification with **Recycle** and **Suspend**
  buttons instead — shown even though the tab is in front, as long as system notifications are
  on. To see the buttons, hover over the notification, or set Deepscape's notification style to
  **Alerts** in System Settings.
- **When macOS itself unloads a hidden tab's page** to free memory, the tab stays suspended until
  you open it, instead of reloading straight away.

Both automatic behaviors can be turned off, and the limit changed, under **Settings → Memory**.

## Saving & Restoring Layouts

The **Layout** menu (in the menu bar, right after **Edit**) exports and imports layouts as JSON files, using the same format as [configuration files](configuration-files.md).

- **Layout › Session › Export…** — save *all* open windows to a single JSON file (the same `session.json` format described under [Session Restore](#session-restore) below).
- **Layout › Session › Import…** — open the windows from a saved session file, *adding* them to whatever is already open (nothing is closed).
- **Layout › Window › Export…** — save the whole window: its full pane tree (splits, tab groups, tabs), the window's size and position, and window options. Browser tabs are saved at their *current* URL (after any in-page navigation).
- **Layout › Window › Import…** — open a saved layout as a brand-new window.
- **Layout › Current Tab › Export…** — save just the selected tab's content (a single surface, or a nested split/group if the tab has been subdivided).
- **Layout › Current Tab › Import…** — add the layout from any JSON file as a new tab in the focused pane.

Each submenu also has **Copy** and **Paste**, which move the same JSON through the clipboard instead of a file — **Window › Copy/Paste** for the whole window (Paste opens a new window), and **Current Tab › Copy/Paste** for the selected tab (Paste adds a new tab). This makes it easy to duplicate a layout between windows.

Import and Paste accept either form: a window layout can be brought in as a tab (its content becomes the tab), and a tab layout can be brought in as a window. When the JSON is malformed or isn't a valid layout, nothing happens and the reason is written to the session log (`~/.deepscape/session.log`).

Relative paths in an imported layout — file URLs, script paths, path arguments, the personalization image — resolve against the layout file’s folder, or your home folder for a pasted layout; absolute and `~` paths are kept, and macros expand as in configuration files. The layout keeps its own title and starting directory.

You can also load a layout straight into a blank tab: on the start page (where you choose **Browser** or **Terminal**), press **⌘O** to pick a JSON file, or **⌘V** to paste one from the clipboard, and its layout replaces that tab's content in place.

### Show Tree

**Layout › Show Tree** opens a floating tool window with a live outline of the whole session — each open window, its scene, and the groups, splits, and leaf panes nested inside, with the selected tab in each group highlighted. It updates automatically as you split, close, rename, or otherwise change any window, so it always reflects the current structure. The window is read-only (a view of the layout, not a way to edit it).

## Session Restore

Deepscape remembers your open windows between runs. As you work, the current set of windows is saved to `~/.deepscape/session.json`; when you launch the app and it has no windows to show yet, it restores that session automatically.

- Blank windows (a lone start page with nothing chosen yet) aren't saved — only windows with real content.
- Windows opened from a project config (via the `ds` command) are restored by reopening their `.deepscape/*.json` file, so they stay in sync with the project. If that file has since been moved or deleted, the window is skipped (noted in the debug log) rather than restored from a stale copy.
- Other windows are restored from a snapshot of their exact layout — splits, tabs, the selected tab and focused pane, current browser URLs, and each terminal's working directory (so it reopens where you left it; a fresh shell, not scrollback).
- Launching via the `ds` command takes precedence: when it opens windows at startup, the saved session is left untouched.
- You can also save and reopen a session on demand with **Layout › Session › Export…** / **Import…** (above). Importing *adds* the file's windows to the ones already open, so it's a handy way to keep and switch between named window sets.

## Settings

See [Settings Window](ui-settings-window.md).

## Preconfigured Windows

You can define tabs, window size, position, and appearance options in configuration files and open preconfigured windows from the terminal with the `ds` command. Each `.json` file in `.deepscape/` gets its own window, and changes to config files are applied automatically. See [Configuration Files](configuration-files.md) for the full format.
