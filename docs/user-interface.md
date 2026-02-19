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

Right-click the toolbar area and select **Remove current tab** to close the active tab.

## Context Menu

Right-click the toolbar area to open the context menu. It contains:

- **Always on top** — keep the window above all other windows.
- **Compact toolbar** — reduce the toolbar height.
- **Hide toolbar / Show toolbar** — toggle toolbar visibility.
- **Hide traffic lights / Show traffic lights** — toggle the close, minimize, and zoom buttons.
- **Edit current tab...** — edit the active tab's URL and title.
- **Add tab...** — add a new tab.
- **Remove current tab** — close the active tab.

When the toolbar is hidden, the context menu also lists all open tabs at the top so you can switch between them.

## Hidden Toolbar Mode

When the toolbar is hidden, the web content fills the entire window. You can still:

- **Drag the window** by grabbing it near the top edge — the cursor will change to a hand.
- **Access the context menu** by right-clicking near the top edge of the window.

## Settings

See [Settings Window](ui-settings-window.md).

## Preconfigured Windows

You can define tabs, window size, position, and appearance options in configuration files and open preconfigured windows from the terminal with the `ds` command. Each `.json` file in `.deepscape/` gets its own window, and changes to config files are applied automatically. See [Configuration Files](configuration-files.md) for the full format.
