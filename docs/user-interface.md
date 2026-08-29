# User Interface

Deepscape is a project-oriented browser for focused work. It is not intended for general-purpose web browsing. The UI is minimalistic, with the ability to completely hide all chrome and show only the content window. Example uses:

- Dashboards and web apps you want to keep visible on your desktop.
- Browsing project-related documentation.
- Previewing apps and sites you are building together with your AI agent.
- Thematic activity such as watching videos across different streaming providers.

I created this tool initially because my favorite browser, Helium, does not support DRM-protected content — streaming services simply don't work there. So Deepscape started as a minimalistic browser that lets me watch Netflix. But it quickly evolved into a general-purpose preconfigurable browser that still works great for the original use case.

## Window

When the app launches, it opens a single window with a blank page showing the Deepscape logo. The window uses a dark color scheme.

You can open additional windows using the `ds` command-line tool (see [Command Line Interface](command-line-interface.md)).

### Dock icon behavior

Clicking the Deepscape dock icon when the app is already running:

- If there are Deepscape windows visible on the current desktop, they are brought to the front.
- If there are no Deepscape windows on the current desktop, a new window is created.

**Multiple desktops tip:** By default, macOS switches spaces on other monitors to show an app's existing windows when you click its dock icon. To prevent this, go to **System Settings → Desktop & Dock → Mission Control** and turn off **"When switching to an application, switch to a Space with open windows for the application"**.

## Tabs

Tabs appear as a segmented control in the toolbar. Click a segment to switch between tabs.

When no tabs are open, a **+** button is shown in the toolbar. Click it to add your first tab.

### Adding a tab

Right-click the toolbar area and select **Add tab...** from the context menu. A sheet appears with two fields:

- **URL** — the address to load (e.g. `example.com`). The `https://` prefix is added automatically if omitted.
- **Title** — the label shown in the tab bar. If left empty, it defaults to the hostname.

Press **Enter** to confirm or **Escape** to cancel. Pressing Escape on an empty field dismisses the sheet.

### Editing a tab

Right-click the toolbar area and select **Edit current tab...** to change the URL or title of the active tab.

### Removing a tab

Right-click the toolbar area and select **Close current tab** to close the active tab.

## Context Menu

Right-click the toolbar area to open the context menu. It contains:

- **Always on top** — keep the window above all other windows.
- **Compact toolbar** — reduce the toolbar height.
- **Hide toolbar / Show toolbar** — toggle toolbar visibility.
- **Hide traffic lights / Show traffic lights** — toggle the close, minimize, and zoom buttons.
- **Edit current tab...** — edit the active tab's URL and title.
- **Add tab...** — add a new tab.
- **Close current tab** — close the active tab.

When the toolbar is hidden, the context menu also lists all open tabs at the top so you can switch between them.

## Split Panes

A window's content can be tiled into multiple **panes**, split horizontally (side
by side) or vertically (stacked), nested to any depth. Each pane is a
self-contained mini-window: it has its own tab bar and its own set of tabs, and any
content — browser, terminal, or plugin app — can go in any pane. Think of it as
laying out several independent Deepscape windows inside one window.

Splits can be defined up front in a config file (see the
[`split`](configuration-files.md#split) field) or created interactively.

### Creating and closing panes

Right-click a pane's tab bar (or use the window's context menu) and choose:

- **Split Horizontally** — divide the active pane into two side-by-side panes.
- **Split Vertically** — divide it into two stacked panes.
- **Close Pane** — close the active pane; its space flows to its neighbors.

A newly created pane starts empty and shows a Browser / Terminal chooser. There are
also leader-key shortcuts for all of these — see
[Keyboard Shortcuts](keyboard-shortcuts.md).

### Resizing panes

Drag the divider between two panes to resize them. Hover shows a highlighted line;
resizing is live and is **not** written back to the config file.

### Navigating panes

For keyboard navigation, every pane behaves like an independent window. The leader
arrow keys, cycling (`[` / `]`), and toggle-to-previous move across the grid of
panes spanning all your windows as if each pane were its own window. While
navigating, the active pane is outlined. Clicking anywhere in a pane also makes it
active.

## Hidden Toolbar Mode

When the toolbar is hidden, the web content fills the entire window. You can still:

- **Drag the window** by grabbing it near the top edge — the cursor will change to a hand.
- **Access the context menu** by right-clicking near the top edge of the window.

## Settings

See [Settings Window](ui-settings-window.md).

## Preconfigured Windows

You can define tabs, window size, position, and appearance options in configuration files and open preconfigured windows from the terminal with the `ds` command. Each `.json` file in `.deepscape/` gets its own window, and changes to config files are applied automatically. See [Configuration Files](configuration-files.md) for the full format.
