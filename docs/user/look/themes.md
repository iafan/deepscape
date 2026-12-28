# Theme Support

Deepscape’s own interface — tab bars, menus, dialogs, Settings — its terminals, and its built-in
pages and apps, such as the Markdown preview and the file browser, share one set of colors and fonts.
A **theme** is a set of colors. A **typography preset** is a set of fonts, sizes and spacing. You
choose a theme for light surfaces, one for dark surfaces, and a typography preset, and you can make
your own.

## Light or dark

**Settings → Theme → Style** picks **Light** or **Dark** (the default) for the whole app.

**Terminal style** next to it lets terminals differ: **Inherit** (the default) follows Style,
while **Light** or **Dark** fixes the style of every terminal that has no style of its own. Use it
for, say, dark terminals in an otherwise light app.

Web pages see the style too: a browser tab reports it as the page’s preferred color scheme, so a
site that offers a dark mode switches to it in a dark tab.

## Choosing a theme

Three settings under **Settings → Theme** choose what’s used:

- **Light theme** — the colors wherever the style is light. **Default (light)** unless you change it.
- **Dark theme** — the colors wherever the style is dark. **Default (dark)** unless you change it.
- **Typography** — fonts, sizes and spacing, for both styles. **Default** unless you change it.

Each list starts with the default, followed by your own presets. If
[Ghostty](https://ghostty.org) is installed, the theme lists end with its themes, including any of
yours in `~/.config/ghostty/themes/`. A Ghostty theme covers only the terminal’s colors, so Deepscape
works out the rest from them.

Any theme can be used for either style. The style still decides what web pages are told: with a dark
theme chosen as **Light theme**, a site opens in its light colors.

## Editing a theme

**Deepscape → Edit Theme** shows the settings on the left and a preview on the right. For example, to
make your own dark theme:

1. Choose **Default (dark)** in the list at the top.
2. Change **Background**. The preview changes, and the list shows **Unsaved** beside the name. The
   rest of the app stays as it is.
3. Click **Save As…** and name the theme.
4. Click **Set as Current Dark Theme**. Dark surfaces across the app take the new colors.

The **Typography** tab works the same way.

- **Save** updates one of your own presets. The default and Ghostty’s themes can’t be changed, so for
  those use **Save As…**.
- **Browsing:** **←** and **→** on the list step through the presets. So do the arrow keys while the
  list has focus; Space opens it.
- **Finding a setting:** click anything in the preview for a menu of the colors, fonts and sizes
  behind it, then choose one to go to its setting.
- **Going back:** a changed setting shows its saved value. Click that to restore it. **Show changed
  only** lists every unsaved change.
- **Two at once:** duplicate the tab to edit two themes side by side. Each has its own unsaved changes.

**Deepscape → Preview Theme** shows the light and dark themes in use side by side.

## Theme files

Your presets are JSON files, one per preset: themes in `~/.deepscape/themes/colors/`, typography in
`~/.deepscape/themes/typography/`. Copy a file there to add a preset. Deepscape follows changes to the
files.

```json
{
  "name": "My Mocha",
  "meta": {
    "author": "Jane Doe",
    "url": "https://example.com/my-mocha",
    "license": "MIT",
    "description": "A darker take on Mocha"
  },
  "colors": { "bg": "#1e1e2e", "fg": "#cdd6f4" }
}
```

- `colors` uses the names the editor shows under each setting, without the `colors.` in front. A
  typography file has `typography` instead, named the same way. Anything left out comes from the
  default.
- `meta` is optional. The editor shows its four fields when you choose the preset, and saving keeps
  them.

If a preset you chose is missing or can’t be read, Deepscape uses the default until it’s back, and says
so in the [session log](../storage/session-log.md).

## Where the theme reaches

Deepscape’s interface, terminals and built-in pages follow the theme directly. Plugin apps can
follow it too: a page that links Deepscape’s theme stylesheet picks up every color and font and
restyles live when you choose another or save a change (see [Theme and UI
framework](../apps/theme-and-ui.md)). Ordinary web pages get only
the light or dark preference.

Next: [Mixed Light and Dark Themes](mixed-light-and-dark.md)
