---
website-description: Animated, time-of-day wallpapers, and the pack format for making your own.
---

# Live Wallpapers

Live wallpapers are scenes drawn as a function of the time of day: the light, sky and stars follow the clock, or stay fixed at a time you pick. They come in **packs**, and the `live-wallpapers` plugin app shows them.

## Using a wallpaper

Create a tab of kind `live-wallpapers`. Its **Edit…** dialog picks a **Pack** and a **Wallpaper**, and either **Follow the clock** or a fixed **Time**; the settings are saved with the tab and apply without reloading it, so a new time eases in. The tab also shows preview controls — pack and wallpaper pickers, a time dial and an **Auto** toggle — for trying packs, scenes and times live. They appear when the mouse moves over the tab and fade out after a few seconds without movement. What they show stays unsaved until **Save** keeps it as the tab’s settings (the same ones the Edit dialog changes); **Reset** returns to the saved settings.

A live wallpaper can also fill the area behind a window's toolbars: in **Personalize…**, choose **Wallpaper** and the `live-wallpapers` app, then pick its pack, wallpaper and time the same way. There it shows no controls.

A pack or wallpaper that is no longer installed falls back to the first available one.

## Installing packs

Packs live in `~/.deepscape/live-wallpapers/`. Each pack is either a `.zip` file or a folder; its name, without the extension, is the pack's id. Packs are picked up as they are added, removed or replaced, and pages showing a changed pack reload it, keeping the wallpaper and time they show. A folder takes precedence over a zip with the same name, so a working copy of a pack (for example a symlink to its source) can stand in for an installed one.

## Pack format

A pack holds an `index.html`, a `manifest.json`, and any resources `index.html` refers to by relative path. `index.html` is a complete page on its own: opened directly in a browser, it shows the pack's first wallpaper following the clock.

The page must cope with any window size, including none at all: its view can measure zero wide or tall, for instance before it is first laid out. A pack that derives its layout from the window's proportions should keep its previous layout until a real size arrives, rather than dividing by zero.

`manifest.json` names the pack and lists its wallpapers:

```json
{
    "name": "Pack name",
    "wallpapers": [
        { "id": "wallpaper-id", "title": "Wallpaper title" }
    ]
}
```

### Wallpaper API

Once its scripts have run, `index.html` exposes `window.LiveWallpaper`, which Deepscape uses to drive it:

| Function | Description |
|---|---|
| `activate(id)` | Show the wallpaper with this id, keeping the current time and mode. |
| `setTime(minutes, { ease })` | Show a fixed time of day, in minutes after midnight (0–1439), and leave automatic mode. With `ease: true` the scene moves to the new time gradually. |
| `setAuto()` | Follow the clock. |
| `getState()` | Returns `{ id, minutes, auto }`: the wallpaper shown, the time it is set to, and whether it follows the clock. |

A pack also reads two optional query parameters when loaded, so its first frame is already the right one: `scene` (a wallpaper id) and `time` (`HH:MM`; absent means follow the clock). A pack has no controls of its own — Deepscape provides them.
