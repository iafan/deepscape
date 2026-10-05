# Mixed Light and Dark Themes

Deepscape’s light or dark style can be set for the whole app, for one window, or for one tab, so a
single screen can mix both. For example, if you prefer a dark app but read a
documentation site that’s easier on the eyes in light colors:

1. Right-click that site’s tab and choose **Style → Light**.
2. The page switches to light colors. Every other tab stays dark.

## Where the style can be set

| Level | Where to set it | Choices |
|---|---|---|
| **App** | **Settings → Theme → Style** | Light, Dark |
| **Window** | **Style** on the window menu (right-click the window’s top edge) | Inherit, Light, Dark |
| **Tab** | **Style** on the tab menu (right-click a tab) | Inherit, Light, Dark |

**Inherit** means “use the style of whatever contains me”. A tab set to Inherit takes the style of
its window; a window set to Inherit takes the app’s. The nearest choice wins: a Light tab in a Dark
window is light.

If a tab holds a layout (see [A tab can hold a layout](../layouts/window-composition.md#a-tab-can-hold-a-layout)),
its style also applies to everything inside it, unless something inside sets its own.

## What the style changes

A tab’s style changes its **content** — the web page, terminal or app inside it. The tab bar keeps
the style of the window it’s in, so one tab bar is always drawn in one style. A light tab in a dark
window shows light content under a dark tab bar.

Web pages receive the style as their preferred color scheme. A site that has a dark mode switches to
it in a dark tab, and back when you change the tab to light.

## Terminals

Terminals have one extra setting: **Settings → Theme → Terminal style**. It applies to terminals
whose style is Inherit all the way up — no style on the terminal’s tab, the tabs containing it, or its
window. **Inherit** (the default) uses the app style; **Light** or **Dark** gives all those terminals
that style. Use it to keep terminals dark in an otherwise light app.

As soon as a terminal’s tab or window has its own style, that style is used instead.

Next: [Window Personalization](personalization.md)
