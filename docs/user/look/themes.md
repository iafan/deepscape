# Theme Support

Deepscape has one theme with a light and a dark variant. The theme covers Deepscape’s own
interface — tab bars, menus, dialogs, Settings — its terminals, and its built-in pages and apps,
such as the Markdown preview and the file browser.

## Light or dark

**Settings → Theme → Style** picks **Light** or **Dark** (the default) for the whole app.

**Terminal style** next to it lets terminals differ: **Inherit** (the default) follows Style,
while **Light** or **Dark** fixes the style of every terminal that has no style of its own. Use it
for, say, dark terminals in an otherwise light app.

Web pages see the style too: a browser tab reports it as the page’s preferred color scheme, so a
site that offers a dark mode switches to it in a dark tab.

## Colors

Each color in the theme has two values, one for light and one for dark. They’re grouped in
Settings as:

- **Colors: Main** — background, foreground, headings, secondary text, links and inline code.
- **Colors: Search Matches** — how Find (⌘F) highlights matches and the current match.
- **Colors: Selection** — selected text.
- **Colors: Terminal** — the terminal cursor and its 16 ANSI colors.
- **Colors: Syntax** — code highlighting in the built-in apps.

**Deepscape → Preview Theme** opens a page showing both variants side by side — page content,
terminal colors, search highlights and selected text — that updates as you change colors or
fonts.

## Fonts and typography

**Settings → Typography** sets three font families, each a CSS font stack, with a base size:

- **Accent font** (Charter) — headings and accents.
- **Regular font** (SF Pro Text) — body text.
- **Monospace font** (JetBrains Mono) — code and terminals.

The **Typography: Headings**, **Subheadings**, **Paragraphs** and **Code** sections set the font,
size, line height, weight and spacing of each kind of text in built-in pages.

**Typography: Terminal** sets the terminal’s font size, weight and line height. Terminals use the
first family in the monospace font stack; if that font isn’t installed, they fall back to the
built-in JetBrains Mono. The weight setting applies only to variable fonts.

## Where the theme reaches

Deepscape’s interface, terminals and built-in pages follow the theme directly. Plugin apps can
follow it too: a page that links Deepscape’s theme stylesheet picks up every color and font and
restyles live when you change one (see [Theme and UI framework](../apps/theme-and-ui.md)). Ordinary web pages get only
the light or dark preference.

Next: [Mixed Light and Dark Themes](mixed-light-and-dark.md)
