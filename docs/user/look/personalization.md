# Window Personalization

When several windows look alike, it takes a moment to find the right one. Personalization gives a
window its own colors on and behind its tab bar, so you can tell it apart — for example, a blue tab
bar for one project’s window and a green one for another’s.

To give a window a colored background behind its tab bar:

1. Right-click the window’s top edge and choose **Personalize…**.
2. Under **Background**, choose **Solid** and pick a color.
3. The window shows the change as you make it. Click **Close** to keep it, or **Revert** to go back
   to how the window looked when you opened the dialog.

The two parts of the dialog are described below.

## Background

A fill drawn behind the window’s top-level tab bar, running a little past it toward the content.
Pick one kind:

- **None** — the theme’s background.
- **Solid** — a single color, with optional transparency.
- **Gradient** — two colors, from the tab bar’s edge (first color) toward the content (second
  color). Leaving one out fades the other into nothing.
- **Image** — a picture file, scaled to cover the area and cropped to fit.
- **Wallpaper** — a plugin app that can run as a wallpaper, such as **Live Wallpapers**, whose
  scenes follow the time of day. The app’s own settings appear below it. A wallpaper takes no
  clicks — the tab bar above it keeps them. The list shows only installed apps that support it.

## Tab bar colors

Each of these can be overridden separately; an unchecked one keeps the theme’s color:

- **Background** — the area behind all the tabs.
- **Inactive tab background** and **Inactive tab text** — tabs that aren’t selected.
- **Active tab background** and **Active tab text** — the selected tab.

These apply to the window’s top-level tab bar; the tab bars of groups inside a split keep the
theme’s colors.

Personalization is saved with the window, in the session and in exported layouts. Layout files
can set it too (the `personalize` field — see [Session / layout config file format](../technical/config-file-format.md)).

Next: [Working in a Browser](../browser/README.md)
