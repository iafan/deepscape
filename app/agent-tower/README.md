# Agent Tower

A Deepscape plugin app that draws a pixel-art apartment tower, one floor per Deepscape tab whose terminal program reports its status (OSC 7501) — a coding agent, a build. Each floor's tenant, a blocky critter in the spirit of Claude's mascot, acts out its program's state:

- **working** — puts on the headphones kept on the desk (and takes them off again when the work's over), types at the desk (code scrolls on the monitor, with the program's progress bar), thinks with a thought bubble (and sometimes a light bulb), sips coffee, paces, explains things to the rubber duck; what the program says it's doing ("Running cd …") shows in a bubble at the room's top left, in the scene's own pixels, until five minutes pass without a report;
- **blocked** — stands facing you, waving, tapping a foot or holding up a sign, with a bubble for what it needs (`?` an answer, `!` permission, a key for a sign-in), while a lamp glows over the door;
- **done** — jumps about in confetti, puts a trophy on the shelf (five earn a crown), then winds down actively: lifts weights, does jumping jacks or yoga, dances, plays pong, waters the plant (which grows) or dangles a feather wand for the cat to pounce at;
- **error** — panics in a cloud of smoke and curses, then slumps at the desk and throws crumpled pages at the bin (they pile up);
- **idle** — lounges: reads, looks out the window, sits on the bed swinging its legs or humming, scrolls its phone (its screen lighting the face), watches TV with a tub of popcorn (more in the evening — the TV stands in the missing front wall, so all you see is its flickering light, and the lamp goes off for it) or pets the cat; after five minutes of that it mostly sleeps (all the more at night).

Around them: rows of city towers stand behind the building as silhouettes, the nearest dark and sharp, each row behind paler and more blurred by the mist; the sky follows the time of day (the sun on its arc; no moon, stars or clouds, so the sky stays calm), lamps fade up at dusk, the weather changes every few hours (overcast, rain, snow in winter), trees follow the season, and the roof has a water tower, a neon sign that names the place by its size — Agent Motel, Inn, Lodge, Hotel, Plaza, Tower, Heights, City, and at nine floors Agentopolis — pigeons and a pumpkin in October. A cat wanders between floors. Cars and people pass in the street.

Every tenant has a personality, and its room shows it: homey, minimalist (next to nothing), cyberpunk (dark walls, neon strips, a glowing `</>` sign, a digital clock), into pink (hearts, frilly curtains, fairy lights, a plush bunny), a car lover (racing-flag band, a car poster, a license plate, a tire or a cone), a bookworm (wainscoting, a bookcase, a diploma), a plant lover (plants hanging, on the sill and in the corner), a space nerd (stars on the walls, a telescope, a rocket) or a musician (a guitar, vinyl on the wall, a speaker). The personality picks the colors — some rooms are dark — and whether there's a clock, a picture, curtains or blinds, a ceiling lamp or a plant, and where. Each room is lit its own way — a warm ceiling lamp, a brighter, cooler one, a cozy sconce over the bed or just a desk lamp — desk included: some face you over a laptop, some sit with their backs to you and the monitor beyond. They sit down and scoot the chair up to the keyboard — in one long push or a few kicks of the legs — and push back before getting up, usually just a little, now and then all the way; the chair stays where they leave it.

A new floor rises out of the one below, lifting the roof; when a tenant moves out, the floors above settle into the gap.

It runs as a tab or as a window's toolbar wallpaper.

## Build

```
cd app/agent-tower && go build -o dist/ds-agent-tower .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/agent-tower`.

## Args

| Key        | Values | Description |
|------------|--------|-------------|
| `lighting` | `clock` (default), `theme`, `day`, `night` | What sets day and night: the local time, the window's light or dark appearance, or always one of them. |
| `demo`     | `true`, `false` (default) | Adds four make-believe tenants that change state every so often. Turned on, they move in one after another; they never fill the caption bubbles, which stay for real programs. |

## How it works

- The manifest subscribes to `programStatus` events (`"events": ["programStatus"]`); `pluginkit` hands each to `Hooks.OnHostEvent`. `tower.go` keeps one tenant per source tab — the latest report wins; its folder (the last part of the terminal's `pwd`), `title` and `app` stick across reports that leave them out, and the floor is named after the folder — counts the reports that entered `done` and `error`, and drops a tenant on `clear` or after a day without reports.
- A page gets the tower embedded at load, then the whole tower as a `{"type":"tenants","tenants":[…]}` tab message on every change, and its settings as `{"type":"settings",…}` (written into its own URL, as `calendar` does).
- The page (`web/js/`) draws on a canvas a whole number of device pixels per art pixel, at 15 frames a second. `layout.js` picks the column count that draws the building biggest; a thin page (a toolbar strip) fits just the rooms. `personality.js` furnishes a tenant's room and `decor.js` draws its themed pieces; `agent.js` turns a tenant's state into a string of randomly chosen activities; `slide.js` glides the floors into place when one comes or goes; `sprites.js`, `room.js`, `building.js`, `sky.js` and `street.js` only draw. Slow-changing parts (sky gradient, skyline, brickwork) are cached in offscreen layers.
- Lighting is a tint the painter multiplies every color by — moonlit blue outdoors at night, lamp-warm in a lit room — except for what gives off light (screens, lamps, neon), which is drawn as is. A room's furniture is also washed toward its wall color, so the tenant, drawn at full color and outlined, stands out from it.
- Hover a floor (in a tab) for its tenant's name, state, message and tallies.
- Deepscape runs the app only while one of its tabs or wallpapers is open, so the tower starts empty and fills as programs report.
