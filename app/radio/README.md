# Radio

A Deepscape plugin app that plays internet radio: a carousel of station cards, one playing at a time. YouTube live streams, videos and YouTube Music playlists play in a hidden browser pane the page owns (see [App-Owned Surfaces](../../docs/webapi/owned-surfaces.md)); direct audio streams play in the page itself.

## Build

```
cd app/radio && go build -o dist/ds-radio .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/radio`.

## Using it

- Scroll, drag, or press ← → to move between stations; press Space to play or stop the centered one.
- Esc brings the playing station back to the center, and a second Esc stops it. Leaving the window also brings it back.
- Clicking a card centers its station; clicking the centered card opens the menu over the dimmed window, and so does Return; ↑ ↓ pick an item, Return runs it, Esc closes the menu. The item under the pointer is highlighted, and the highlight clears when the pointer leaves it; a click runs the item it lands on. **Stop** stops the centered station when it's the one playing, and **Play** plays it otherwise; **Show Web Page** opens the playing YouTube page in a window of its own; **Hide Web Page** takes it away again without interrupting playback; **Settings…** opens the Settings window.
- The first YouTube station asks to let the app control YouTube pages.

## Settings

The Settings window edits the station list: add, remove, rename and reorder stations (drag a row by its handle, or focus the handle and press ↑ ↓). To add a station, paste its URL into the field under the list (or type it and press Return). A new or edited URL fills its row in: the URL is trimmed to what identifies the station, the name becomes the station's own (a YouTube video's channel and title, or the name a stream's server announces) unless you've typed one, and a thumbnail shows. **Stream Volume** sets the volume direct audio streams play at; a YouTube station keeps its own player's volume. Changes save to `settings.json` beside the binary a moment after you make them (and when the window closes), and every open radio picks them up without stopping playback — a stream already playing follows the volume slider. **Restore Built-in Stations** brings back the built-in list and keeps the volume; without a `settings.json`, the built-in stations play at full volume.

A YouTube URL (`youtube.com`, `music.youtube.com`, `youtu.be`) plays in the pane; any other http(s) URL is treated as an audio stream. A YouTube link keeps only its video: `https://www.youtube.com/watch?v=ID`, whatever playlist, index, timestamp or tracking parameters it came with — except on YouTube Music, where the playlist is the station and its `list` stays. A station whose URL is neither stays in the list but is left off the carousel.

## How it works

- `<uuid>/?<args>` serves the page with the stations embedded; with `view=settings` it serves the Settings window instead, which the menu opens as a named window (`window.open("deepscape://app/radio/?view=settings", …)`). `settings` reads (`GET`), saves (`PUT`) and restores the built-in stations in (`DELETE`) `settings.json`, where `"stations": null` stands for the built-in list. `meta?url=` describes a station URL — its canonical form, kind and title, plus a YouTube video's channel and thumbnail from YouTube's oEmbed endpoint, or a stream's `icy-name` header — since the pages can't ask either (CORS); results are cached for the app's lifetime.
- The Settings window is Deepscape's settings renderer (`deepscape://ui/settings.js`, see [UI Components](../../docs/webapi/ui-components.md)) laid out from the schema in `web/settings.json` (served as `settings.json`), which the app also takes the stream volume's default and range from; the station list is the app's own control, `<radio-station-list>` (`web/static/station-list.js`). Edits save shortly after they stop, and on closing the window.
- The manifest's `surfaces` declaration injects `surfaces/youtube.js` into the pane on YouTube hosts. It reports each change between loading, playing and paused, answers the page's `state` call, and picks the video's lowest quality.
- The pane, keyed `player`, outlives a reload of the page, which finds it again and picks the playing station back up. Stopping closes it.
- After each save, and on the stdin `args` event, the app pushes the stations and stream volume to every open tab as a `{"type":"settings","stations":…,"streamVolume":…,"query":…}` tab message; the page re-renders and writes `query` into its own URL instead of reloading, so playback carries on.
