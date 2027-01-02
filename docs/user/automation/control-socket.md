# Letting Programs Control Deepscape

A script or a coding agent sometimes needs to rearrange your windows while they’re open: put a test
run in a tab next to your editor, or gather related tabs into one group. [The `ds` CLI
tool](ds-cli.md) opens and closes whole workspaces; the control socket lets a program see the
windows you have and work with single tabs.

A **socket** is a file that two programs on the same Mac can talk through. A program connects to
Deepscape’s, then sends commands as lines of JSON, and Deepscape answers each one the same way.

## Turning it on

Turn on **Settings → Automation → Let programs control Deepscape** (off by default). The socket
appears at `~/.deepscape/ds.sock`, and disappears when you turn the setting off, which also
disconnects every program.

Terminals in Deepscape have the socket’s path in the `DS_SOCKET` environment variable.

## Trying it

In a Deepscape terminal:

1. Connect to the socket:

   ```sh
   nc -U "$DS_SOCKET"
   ```

2. Type a command and press **Return**:

   ```json
   {"cmd": "tree"}
   ```

3. Deepscape asks whether to allow the program. Click **Allow**.
4. The reply is one line of JSON describing your windows, groups and tabs.

Press **⌃C** to disconnect.

## Permission

Deepscape asks about a program when it sends its first command, in a dialog that stays on top of
whatever app you’re using. The question names the program and, if it runs in a Deepscape terminal,
the tab it’s in.

- **Allow** lasts until the program disconnects. The next connection asks again, so a script that
  sends several commands should keep one connection open.
- **Don’t Allow** disconnects the program and blocks it until you quit Deepscape or turn the setting
  off and on.

An allowed program can see the titles, addresses and settings of your tabs, and can run commands,
since it can open terminals and change what they run. It can’t see or change anything in your
[privacy windows](../browser/privacy-mode.md), only in [private windows it opens
itself](#private-windows).

### Controlling a page

A page in one of your tabs can hold your mail or your bank account, so a program has to ask again
before it controls one. The question shows over the tab itself, and Deepscape highlights the tab and
sends a notification that leads to it.

- **Allow** covers that one tab until the program disconnects, including any other site the program
  opens in it, signed in as you.
- **Don’t Allow** keeps the program out of that tab until it disconnects. It can ask about others.

A tab that a program controls shows a small pointer icon until the program disconnects, and so do the
tabs around it. Click the icon to go to the controlled tab.

A program needs no permission for the pages in [private windows it opens itself](#private-windows),
which hold nothing of yours. It can never control Deepscape’s own pages, such as Settings.

What a page says isn’t always what you want: text on a page can try to give instructions to a coding
agent that reads it. For testing a site, private windows are the safer choice.

## Sending commands from a script

This Node.js script opens a page as a new tab in the group you’re working in:

```js
import { connect } from "node:net";
import { createInterface } from "node:readline";

const socket = connect(process.env.DS_SOCKET);
const waiting = new Map();
let lastId = 0;

createInterface({ input: socket }).on("line", (line) => {
  const reply = JSON.parse(line);
  if (reply.id === undefined) return; // a status message, not a reply
  const { resolve, reject } = waiting.get(reply.id);
  reply.ok ? resolve(reply.result) : reject(new Error(reply.error.message));
});

function send(cmd, parameters = {}) {
  const id = ++lastId;
  socket.write(JSON.stringify({ id, cmd, ...parameters }) + "\n");
  return new Promise((resolve, reject) => waiting.set(id, { resolve, reject }));
}

const { windows } = await send("tree");
const front = windows.find((w) => w.frontmost);
await send("open-layout", {
  group: front.activeGroup,
  layout: { type: "surface", kind: "browser", currentUrl: "https://example.com" },
});
socket.end();
```

## Messages

Each message is a JSON object on a line of its own.

| Message | Form |
|---|---|
| Command | `{"id": 1, "cmd": "select-tab", "tab": "…"}` — a command’s parameters sit beside `cmd` |
| Reply | `{"id": 1, "ok": true, "result": {…}}` |
| Failure | `{"id": 1, "ok": false, "error": {"code": "not-found", "message": "…"}}` |
| Waiting for you | `{"status": "waiting-for-approval"}`, sent when Deepscape asks for permission. With a `tab`, the question is about controlling that tab |

`id` is any value you choose; the reply repeats it. Commands run one at a time, in the order you send them.

## Commands

| Command | Parameters | What it does |
|---|---|---|
| `tree` | — | Lists your windows and everything in them |
| `open-layout` | `layout` or `file`, `group`, `private`, `baseDir` | Opens a layout as new windows, or as a tab in `group` |
| `save-layout` | `window` or `tab`, `file`, `overwrite` | Gives you the layout of a window or tab, or saves it to a file |
| `select-tab` | `tab` | Shows a tab, selecting the tabs around it too |
| `move-tab` | `tab`, `group`, `index` | Moves a tab to another group, or to another place in its own |
| `edit-tab` | `tab`, and the properties to change | Changes what **Edit…** on the tab menu does: title, address, command and so on |
| `close-tab` | `tab` | Closes a tab |
| `close-window` | `window` | Closes a window |
| `split` | `tab` or `group`, `orientation` | Splits a tab or a group, opening a New Tab beside it |
| `add-pane` | `split`, `index` | Adds a pane to a split |
| `swap-panes` | `split`, `index` | Swaps two neighboring panes |
| `resize-panes` | `split`, `ratios` | Changes the sizes of a split’s panes |
| `wrap` | `tab`, `group` or `split` | Puts something in a new group |
| `unwrap` | `group` | Takes a group away and leaves its content in its place |

These work inside the page of a browser tab (see [Working in a page](#working-in-a-page)):

| Command | Parameters | What it does |
|---|---|---|
| `navigate` | `tab`, `url` or `action`, `wait` | Goes to an address, or back, forward or reload |
| `wait-for` | `tab`, `selector`, `text`, `url` or `state`, `gone` | Waits until something is on the page |
| `read-page` | `tab`, `format`, `selector` or `ref` | Gives you what the page says |
| `read-console` | `tab`, `level`, `since` | Gives you the page’s console messages and errors |
| `click` | `tab`, `selector` or `ref`, `count`, `modifiers` | Clicks something |
| `type` | `tab`, `text`, `selector` or `ref`, `clear` | Types text |
| `press-key` | `tab`, `key`, `selector` or `ref` | Presses a key |
| `select-option` | `tab`, `selector` or `ref`, `label` or `value` | Picks from a drop-down list |
| `run-script` | `tab`, `script`, `args`, `world` | Runs JavaScript in the page |
| `screenshot` | `tab`, `full`, `selector` or `ref`, `file`, `overwrite`, `format` | Takes a picture of the page |
| `answer-dialog` | `tab`, `accept`, `text`, `files` | Answers a dialog or file picker the page opened |

Windows, groups, splits and tabs are named by the ids in the `tree` reply. The ids of groups, splits
and tabs change when Deepscape restarts, and undoing a layout change gives groups and splits new
ones.

### `tree`

The result holds `windows`, each with:

| Field | Meaning |
|---|---|
| `id`, `title` | The window’s id and title |
| `frontmost` | Whether it’s the front window |
| `activeGroup` | The id of the group you’re working in |
| `private` | `true` for a [private window](#private-windows) the program opened |
| `content` | What the window shows: one of the items below |

| Item | Fields |
|---|---|
| `"type": "group"` | `id`, and `tabs`: each with `id`, `title`, `selected` and its own `content` |
| `"type": "split"` | `id`, `orientation` (`horizontal` or `vertical`), `children`, and `ratios`: the share of the split each child takes, adding up to 1 |
| `"type": "surface"` | `kind` (`browser`, `terminal`, `app`, `new` or `detached`), a browser’s `url`, an app’s `app` name |

Your privacy windows are left out, and a privacy tab in a regular window is listed as just
`{"private": true}`. The program’s own private tabs are listed in full, with `"private": true` added.

### `open-layout`

- `layout` — a window or tab layout, in the [Session / layout config file
  format](../technical/config-file-format.md). **Layout → Copy** on a tab’s or window’s menu gives
  you one to start from, and so does [`save-layout`](#save-layout).
- `file` — instead of `layout`: a file to read it from, as a full path or one starting with `~`.
- `group` — optional: the group to open the layout in, as one tab. It takes the place of the
  selected tab if that’s a blank New Tab, and is added at the end otherwise. Without `group`, the
  layout opens as new windows.
- `private` — optional: `true` opens the new windows as [private windows](#private-windows). It can’t
  go with `group`: a tab opened in a private window’s group is private anyway.
- `baseDir` — optional: the folder that relative paths in the layout start from. The default is the
  file’s folder, or your home folder for a `layout`.

The result holds the new `tab`’s id, or the ids of the new `windows`.

### `save-layout`

- `window` or `tab` — what to save, with everything inside it. One that is or holds a private tab
  can’t be saved.
- `file` — optional: the file to save to, as a full path or one starting with `~`. Its folder has to
  exist.
- `overwrite` — optional: `true` replaces a file that already exists. Without it, the command fails.

The result holds the `layout` itself, ready for `open-layout`, or the path of the saved `file`.

```json
{"cmd": "save-layout", "tab": "…", "file": "~/layouts/dev.json"}
{"cmd": "open-layout", "file": "~/layouts/dev.json", "group": "…"}
```

### `select-tab`

`tab` is the tab to show. Its window stays where it is, even behind others.

### `move-tab`

- `tab` — the tab to move, with everything inside it.
- `group` — the group to move it to. It can be in another window, but not inside the tab itself.
- `index` — optional: which gap between the group’s tabs to put it in, where 0 is before the first
  tab. The default is after the last.

The result holds the `group` and the tab’s `index` in it.

A tab can’t move into a group inside itself, and a tab with [its own
ports](../technical/config-file-format.md#ports) or [a file it’s kept in](../layouts/synced-tabs.md) can’t
move into another such tab: both fail with `not-allowed`.

### `edit-tab`

`tab` is the tab to edit. Beside it, give the properties to change:

| Property | Tabs | Meaning |
|---|---|---|
| `title` | all | A fixed label. `null` makes the label automatic |
| `initialUrl` | browser | The starting URL, which an open page goes to at once. Text that isn’t an address is searched for |
| `autoOpen` | browser | Whether the page loads as soon as the tab opens |
| `command` | terminal | The command to run. `null` makes the tab an interactive shell |
| `initialDir` | terminal | The folder to start in: a full path, or one starting with `~` |
| `autorun` | terminal | Whether the command starts as soon as the tab opens |
| `args` | app | The app’s settings to change: `{"root": "~/Projects", "hidden": true}`. On/off settings are `true` or `false`, number settings are numbers, and the rest are strings |

Properties you leave out, and settings you leave out of `args`, keep their values; `null` clears one.
If any value is wrong, nothing changes.

```json
{"cmd": "edit-tab", "tab": "…", "title": "Tests", "command": "npm test", "autorun": true}
```

A terminal that’s already running keeps going, and uses the new settings the next time it starts.

The result holds all of the tab’s properties, so `edit-tab` with only `tab` reads them.

### `close-tab`

`tab` is the tab to close, with everything inside it. This works like **Close Tab** on the tab menu,
so Deepscape may ask you first if the tab holds several others. The result’s `status` says what
happened:

| `status` | Meaning |
|---|---|
| `closed` | The tab closed |
| `asking` | Deepscape is asking you whether to close the tabs inside it |
| `cleared` | It was the last tab, and a New Tab took its place |
| `window-closed` | It was the last tab, and its window closed too |

A tab holding one of your privacy tabs can’t be closed this way.

### `close-window`

`window` is the window to close. This works like the window’s close button, so Deepscape may ask you
first. The result’s `status` says what happened:

| `status` | Meaning |
|---|---|
| `closed` | The window closed |
| `asking` | Deepscape is asking you whether to close its tabs |
| `cleared` | The tabs closed, and the window stayed open on a New Tab |

A window holding one of your privacy tabs can’t be closed this way.

### `split`

- `tab` or `group` — what to split. A `tab` splits as its menu does: if it’s alone in its group and has
  no name of its own, the group is split; otherwise the split goes inside the tab (see [Splitting a
  tab](../layouts/changing-layout.md#splitting-a-tab)). A tab that already holds a layout can’t be
  split.
- `orientation` — `horizontal` for side by side, `vertical` for stacked.

The result holds the new pane’s `group` and its New Tab’s id as `tab`. To put something there, open it in
that group, where it takes the New Tab’s place:

```json
{"cmd": "split", "tab": "…", "orientation": "horizontal"}
{"cmd": "open-layout", "group": "…", "layout": {"type": "surface", "kind": "terminal"}}
```

`split`, `add-pane`, `wrap` and `unwrap` leave the focus where it is.

### `add-pane`

- `split` — the split to add a pane to. All its panes make room.
- `index` — optional: where the pane goes, where 0 is first. The default is last.

The result holds the new pane’s `group` and `tab`, as for [`split`](#split).

### `swap-panes`

Swaps the pane at `index` in `split` with the one after it, where 0 is the first. Each keeps its size.

### `resize-panes`

- `split` — the split whose panes to resize.
- `ratios` — optional: a number for each pane, in proportion to the size it should have, such as
  `[2, 1]`. None can be less than 5% of the split. Without `ratios`, all panes get the same size.

The result holds the new `ratios`, adding up to 1.

### `wrap`

Works like **Wrap in Group** on the menu of a `group` or a `split`, or **Wrap Content in Group** on the
menu of a `tab`: give one of them. The result holds the new `group` and its only `tab`.

### `unwrap`

`group` is the group to take away, as **Unwrap Group** does. It must have a single tab, whose content
takes the group’s place. If that content is a page, terminal or app, the group has to be inside another
tab.

## Working in a page

These commands work in browser tabs. Deepscape [asks you](#controlling-a-page) before a program’s first
one in each of your tabs. The tab doesn’t have to be showing, and a page that isn’t loaded yet is loaded
first.

All of them take:

- `tab` — the tab to work in.
- `timeout` — optional: how long to wait, in milliseconds, up to 300000 (5 minutes). The default is
  30000. The time you take to answer Deepscape’s question doesn’t count.

They can fail with:

| Error | Meaning |
|---|---|
| `not-allowed` | You didn’t allow the program to control this tab |
| `not-a-page` | The tab isn’t a browser tab, or shows one of Deepscape’s own pages |
| `load-failed` | The page couldn’t be loaded |
| `timeout` | What the command was waiting for took too long |
| `navigated` | The page went away while the command was working in it |
| `dialog-open` | The page has a dialog open, which has to be [answered](#answer-dialog) first |

### Pointing at an element

Commands that work on one element take one of:

- `ref` — a short name such as `e4`, which [`read-page`](#read-page) gives each link, button and field.
  It lasts until the page goes away.
- `selector` — a CSS selector, which has to match exactly one element.

The error is `not-found` when there’s no such element, and `ambiguous` when a selector matches several.

### Hidden tabs and pop-ups

In a tab that isn’t showing, a page’s animations stand still, so a site that waits for one to finish may
need its tab selected with [`select-tab`](#select-tab).

A pop-up a program opens becomes a tab next to the page’s, without being selected. In one of your
windows, the program has to ask about it like any other tab.

### `navigate`

- `url` — the address to go to, in full: `https://example.com`.
- `action` — instead of `url`: `back`, `forward` or `reload`.
- `wait` — optional: `false` returns at once. Otherwise, the reply comes when the page has loaded.

The result holds the page’s `url` and `title`, and the `status` its server answered with, such as 200
or 404. Going back or forward with nowhere to go gives the error `not-found`.

### `wait-for`

Give one of:

- `selector` — a CSS selector: waits for a visible element that matches it.
- `text` — waits for this text on the page.
- `url` — waits until the page’s address contains this.
- `state` — `loaded`: waits until the page has finished loading.

With `gone` set to `true`, it waits until the element, text or address is no longer there.

```json
{"cmd": "wait-for", "tab": "…", "text": "Order confirmed"}
```

It keeps waiting if the page leads to another one. The result holds the page’s `url` and `title`.

### `read-page`

- `format` — optional:
  - `outline` (the default) lists what a person would see: headings, text, links, buttons and fields.
  - `text` is the page’s plain text.
  - `html` is its HTML.
- `selector` or `ref` — optional: [the element](#pointing-at-an-element) to read, instead of the whole
  page.

The result holds the page’s `url` and `title`, and the `content`. A page over 100,000 characters is cut
short, and `truncated` is `true`.

An outline looks like this:

```
# Sign in
[e1] textbox (email) "Email" (required) = "ann@example.com"
[e2] textbox (password) "Password" = (hidden)
[e3] checkbox "Remember me" (checked)
[e4] button "Sign in"
[e5] link "Forgot your password?" → /reset
```

Frames from another site are mentioned, but not listed.

### `read-console`

Gives you what the page wrote to its console, along with its errors and failed requests. That includes
messages from before the program connected, so it can look into something that just went wrong.

- `level` — optional: the least serious messages to include: `debug` (the default, which is all of
  them), `log`, `info`, `warning` or `error`.
- `since` — optional: the `time` of an earlier result, for only what’s new.

```json
{"cmd": "read-console", "tab": "…", "level": "error"}
```

The result holds the page’s `url` and `title`, the `time` to use as `since`, and the `messages`, oldest
first:

| Field | Meaning |
|---|---|
| `level`, `text` | How serious it is, and what it says |
| `source` | `console` for the page’s own messages, `exception` for errors in its code, or what else reported it, such as `network` or `security` |
| `time` | When it was written, in seconds since 1970 |
| `url`, `line`, `column` | Where in the page’s code it comes from, if known |
| `repeat` | How many times in a row, if more than once |
| `stack` | For errors: the calls that led to it |

Only about the last 100 messages of the current page are available. `dropped` says how many earlier ones
are gone. If you have Web Inspector open on the page, it stays as it is. The error `failed` means that this
version of macOS doesn’t let Deepscape read the console.

### `click`

Clicks the middle of [an element](#pointing-at-an-element), as if with a mouse. Your own pointer doesn’t
move. The page scrolls to the element if needed, and the command waits until it can be clicked: visible,
enabled, not covered and not moving.

- `count` — optional: `2` for a double click, `3` for a triple one.
- `modifiers` — optional: a list of the keys to hold: `cmd`, `shift`, `option`.

```json
{"cmd": "click", "tab": "…", "ref": "e4"}
```

The result holds the page’s `url` and `title`. If the click opened a dialog or a file picker, it has a
`dialog` too, for [`answer-dialog`](#answer-dialog). To wait for what the click leads to, follow it with
[`wait-for`](#wait-for).

The error is `not-clickable` if the element can’t be clicked in time, with the reason. It’s also the
error for drop-down lists and date or color fields, whose menus would open over what you’re doing: use
`select-option` and `type` for those.

### `type`

- `text` — the text to type. A line break presses Return.
- `selector` or `ref` — optional: [the field](#pointing-at-an-element) to type in, after what it holds.
  Without it, the text goes where the page’s cursor is.
- `clear` — optional: `true` replaces what the field holds.

A date, time or color field takes its whole value at once: `2026-01-31`, `14:30`, `#ff8800`.

The result is like that of `click`.

### `press-key`

- `key` — a character, or one of `enter`, `tab`, `escape`, `space`, `backspace`, `delete`, `up`, `down`,
  `left`, `right`, `home`, `end`, `pageup`, `pagedown` and `f1` to `f12`. Put `cmd+`, `shift+`,
  `option+` or `ctrl+` in front to hold those: `shift+tab`.
- `selector` or `ref` — optional: [the element](#pointing-at-an-element) to press it in. Without it, the
  key goes to whatever has the page’s focus.

Only the page gets the key: `cmd+w` doesn’t close a tab, and `cmd+c` doesn’t change your clipboard.
`cmd+a` does select everything in the field.

A key that would open a drop-down list, or one pressed in a date or color field, gives the error
`not-clickable`: use `select-option` and `type` for those.

### `select-option`

Picks an option of [a drop-down list](#pointing-at-an-element), without opening it.

- `label` — the option’s text.
- `value` — instead of `label`: the option’s value in the page’s HTML.

The result adds the `label` and `value` picked. The error is `not-found` if there’s no such option.

### `run-script`

- `script` — the code, as the body of an async function: use `return` to give back a value, and
  `await` to wait for something.
- `args` — optional: an object whose entries become variables in the script.
- `world` — optional: `page` (the default) shares the site’s own variables; `isolated` sees the same
  page but not its variables.

```json
{"cmd": "run-script", "tab": "…", "script": "return document.querySelector(name).textContent", "args": {"name": "h1"}}
```

The result’s `value` is what the script returned, as JSON, or `null` if it returned nothing. A script
that fails gives the error `script-error`. One that times out, or opens a dialog, keeps running, but its
value is lost.

### `screenshot`

Takes a picture of the part of the page that’s in view, or would be if its tab were showing.

- `full` — optional: `true` takes the whole page, from top to bottom. Images that the page would load
  only when you scroll to them are loaded first, for up to 10 seconds.
- `selector` or `ref` — optional: [the element](#pointing-at-an-element) to take a picture of, all of it.
  The page scrolls to it first.
- `file` — optional: the file to save the picture to, as a full path or one starting with `~`. Its
  folder has to exist.
- `overwrite` — optional: `true` replaces a file that already exists. Without it, the command fails.
- `format` — optional: `png` or `jpeg`. The default follows the file’s name, and is `png` otherwise.

```json
{"cmd": "screenshot", "tab": "…", "selector": "#chart", "file": "~/Desktop/chart.png"}
```

The result holds the picture’s `width` and `height` in pixels and the path of the saved `file`. Without
`file`, it holds the `image` itself, as base64. The error is `too-large` for a page too long to take
whole, or a picture too big for a reply, which has to go to a `file`.

Some sites have their own way of loading things as you scroll, and those can still be missing from a
`full` picture.

### `answer-dialog`

A page stands still while a dialog it opened with `alert`, `confirm` or `prompt` is up, and other
commands fail with `dialog-open`. That error has a `dialog` with its `type`, `message` and, for a prompt,
the `defaultText`.

- `accept` — optional: `false` is Cancel. The default is OK.
- `text` — optional: what to answer a `prompt` with, instead of its default text.

If a program’s click asks for a file, the window for choosing one doesn’t appear; the page waits for the
program’s answer:

- `files` — the files to choose, as a list of paths. The `dialog` in the click’s result says whether the
  page takes `multiple` files or `folders`.

You can still answer a dialog yourself; the first answer counts. A file picker is only the program’s to
answer, and is cancelled if it disconnects. The result describes the dialog, and
`no-dialog` is the error when there’s none.

## Private windows

A program can open private windows of its own, to test a site as a new visitor sees it, for example:

```json
{"cmd": "open-layout", "private": true, "layout": {"type": "surface", "kind": "browser", "initialUrl": "https://example.com", "autoOpen": true}}
```

They work like [privacy windows](../browser/privacy-mode.md), with a throwaway session that belongs to
the connection:

- Windows opened over one connection share cookies and sign-ins with each other, but not with your
  tabs, your privacy windows or another connection. To act as two separate visitors, open two
  connections.
- Only that connection can see and control them, wherever their tabs are moved.
- They stay open when the program disconnects, out of reach of any program. To leave nothing behind,
  close them with [`close-window`](#close-window) first.

Next: [Apps (Plugins)](../apps/README.md)
