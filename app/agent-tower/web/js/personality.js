// Each tenant's taste: what its room looks like and what's in it. A
// personality sets the palette (some rooms dark), which fixtures the room has
// at all — a clock, a picture, curtains, a ceiling lamp, a plant — and where
// they go, and its own touches: neon for the cyberpunk, hearts and a plush for
// the one into pink, a tire and a license plate for the car lover, next to
// nothing for the minimalist. All of it is seeded by the tenant's key, so a
// room looks the same on every load.
import { rng, hash } from './pixel.js';

const FLOORS = {
  wood: { base: '#a8754a', light: '#c08a5a', dark: '#7a5236' },
  pale: { base: '#d8c8a8', light: '#e6d8bc', dark: '#b8a888' },
  dark: { base: '#2c2a36', light: '#3c3a48', dark: '#1c1a24' },
  carpet: { base: '#e8a8c0', light: '#f2bcd0', dark: '#d090a8' },
  concrete: { base: '#9a9a96', light: '#acaca8', dark: '#7c7c78' },
};

// weight      how common the personality is
// walls       wall colors, one picked; patterns likewise
// window      curtains, frills (curtains with a valance), blinds or bare
// poster      the chance of a picture over the bed, and its kinds
// clock       the chance of a clock, and its kinds
// plant       the chance of a potted plant, and its kinds
// corner      what stands in the room's right corner ('plant' for the plant)
// wallPiece   what hangs over the desk (null for nothing)
// touches     the chance of each touch (see decor.js)
// lights      how it lights the room after dark (see roomTint)
// hats        what the agent wears
const PERSONALITIES = {
  homey: {
    weight: 3,
    walls: ['#e9dcc0', '#cfe0d4', '#f0d2c4', '#efe2a8', '#d2e4ee', '#d6d4ec'],
    patterns: ['plain', 'stripes', 'dots', 'diamonds'],
    floor: 'wood', window: ['curtains'],
    blankets: ['#d9534f', '#3a7bd5', '#4caf7a', '#f2a541', '#8e6bd8'], curtains: ['#d9534f', '#3a7bd5', '#4caf7a', '#f2a541'],
    poster: [0.9, ['mountain', 'sunset', 'cat', 'wave', 'spark']], clock: [0.8, ['analog']],
    plant: [0.8, ['fern', 'flower']], corner: ['plant'], wallPiece: [null, null, 'photos'],
    touches: { rug: 0.6 }, lights: ['ceiling', 'cozy', 'desk'], hats: [null, 'beanie', 'cap', 'sprout'],
  },
  minimal: {
    weight: 2,
    walls: ['#f0f0ec', '#e6e6e2', '#dcdad4'], patterns: ['plain'],
    floor: 'pale', window: ['bare', 'blinds'],
    blankets: ['#e8e8e4', '#cfcfcb', '#8a8a86'], curtains: ['#e8e8e4'],
    poster: [0.25, ['line']], clock: [0.35, ['analog']],
    plant: [0.4, ['cactus']], corner: ['plant'], wallPiece: [null],
    touches: {}, lights: ['bright', 'desk'], hats: [null],
  },
  cyber: {
    weight: 2,
    walls: ['#1b1630', '#121a2c', '#22182e'], patterns: ['grid'],
    floor: 'dark', window: ['blinds'],
    blankets: ['#2a2a44', '#3a1a4a'], curtains: ['#2a2a44'],
    poster: [0.7, ['neon', 'spark']], clock: [0.8, ['digital']],
    plant: [0.1, ['cactus']], corner: ['speaker', null], wallPiece: ['neonSign'],
    touches: { neonStrips: 1 }, lights: ['neon'], hats: ['glasses', 'headphones'],
  },
  pink: {
    weight: 2,
    walls: ['#f6c6d8', '#f7d6e4', '#ecbad2'], patterns: ['hearts', 'dots', 'plain'],
    floor: 'carpet', window: ['frills'],
    blankets: ['#ff7aa8', '#ffb3cf', '#e86f9a'], curtains: ['#ff9ac0', '#ffffff'],
    poster: [0.8, ['heart', 'cat']], clock: [0.6, ['analog']],
    plant: [0.8, ['flower']], corner: ['plant'], wallPiece: ['heartFrame', null],
    touches: { plush: 1, fairyLights: 0.7, rug: 0.8 }, rugs: ['#ff9ac0', '#ffffff'], lights: ['cozy', 'ceiling'], hats: ['bow'],
  },
  cars: {
    weight: 2,
    walls: ['#c8d0d8', '#3a4a5a', '#d8d0c0'], patterns: ['checker', 'plain'],
    floor: 'concrete', window: ['blinds', 'bare'],
    blankets: ['#d84a3a', '#2a2c34'], curtains: ['#2a2c34'],
    poster: [1, ['car']], clock: [0.6, ['analog', 'digital']],
    plant: [0.1, ['cactus']], corner: ['tire', 'cone'], wallPiece: ['plate'],
    touches: {}, lights: ['bright', 'ceiling'], hats: ['cap'],
  },
  books: {
    weight: 2,
    walls: ['#2f4a3a', '#2a3550', '#e8dcc0'], patterns: ['wainscot'],
    floor: 'wood', window: ['curtains'],
    blankets: ['#7a3a2a', '#3a5a3a', '#2a3550'], curtains: ['#7a3a2a', '#3a5a3a'],
    poster: [0.5, ['map']], clock: [0.9, ['analog']],
    plant: [0.5, ['fern']], corner: ['bookcase'], wallPiece: ['diploma', null],
    touches: { rug: 0.8 }, rugs: ['#7a3a2a', '#5a4a8a'], lights: ['desk', 'cozy'], hats: ['glasses'],
  },
  plants: {
    weight: 2,
    walls: ['#d8ecd0', '#e6f0d8', '#cfe0c8'], patterns: ['plain', 'dots'],
    floor: 'wood', window: ['curtains', 'bare'],
    blankets: ['#4caf7a', '#e8dcc0'], curtains: ['#f4efe2', '#a8d0a0'],
    poster: [0.5, ['mountain', 'wave']], clock: [0.4, ['analog']],
    plant: [1, ['fern', 'flower']], corner: ['plant'], wallPiece: [null],
    touches: { hangingPlant: 1, sillPlant: 1, rug: 0.4 }, lights: ['ceiling', 'bright'], hats: ['sprout'],
  },
  space: {
    weight: 2,
    walls: ['#1a2040', '#222a4a'], patterns: ['stars'],
    floor: 'dark', window: ['bare', 'blinds'],
    blankets: ['#3a4a8a', '#2a2c44'], curtains: ['#2a2c44'],
    poster: [1, ['planet']], clock: [0.5, ['digital', 'analog']],
    plant: [0.2, ['cactus']], corner: ['telescope'], wallPiece: ['rocket'],
    touches: {}, lights: ['cozy', 'desk'], hats: [null, 'sprout'],
  },
  music: {
    weight: 2,
    walls: ['#3a2a3a', '#e6d8c8', '#2a3a3a'], patterns: ['plain', 'stripes'],
    floor: 'wood', window: ['curtains', 'blinds'],
    blankets: ['#2a2a2a', '#c0392b'], curtains: ['#2a2a2a', '#7a3a5a'],
    poster: [1, ['band']], clock: [0.4, ['analog']],
    plant: [0.3, ['fern', 'cactus']], corner: ['guitar', 'speaker'], wallPiece: ['vinyl'],
    touches: { rug: 0.5 }, lights: ['cozy', 'ceiling', 'desk'], hats: ['beanie', 'headphones'],
  },
};

const NAMES = Object.keys(PERSONALITIES);
const RUGS = ['#b6544a', '#4a6fb6', '#5a9a5a', '#a0784a', '#8a5ab6'];

// Where a clock can hang, centered: over the chair, well clear of the window;
// high in the right corner; or over the bed when no picture hangs there. A
// digital clock is wider, so it sits a little further in from either side.
const CLOCK_SPOTS = {
  chair: { x: 80, y: 6 },
  chairWide: { x: 82, y: 6 },
  corner: { x: 113, y: 6 },
  cornerWide: { x: 110, y: 6 },
  bed: { x: 29, y: 10 },
};

function pickWeighted(r, names) {
  let total = 0;
  for (const n of names) total += PERSONALITIES[n].weight;
  let x = r() * total;
  for (const n of names) if ((x -= PERSONALITIES[n].weight) < 0) return n;
  return names[names.length - 1];
}

// The style of the room for the tenant `key` — its personality and all the
// room's choices. `layouts` are the desk arrangements to pick from (see
// `DESKS` in agent.js).
export function furnish(key, layouts) {
  const r = rng(hash(key) ^ 0x9e3779b9);
  const personality = pickWeighted(r, NAMES);
  const P = PERSONALITIES[personality];
  const chance = p => r() < p;
  const desk = r.pick(layouts);

  const poster = chance(P.poster[0]) ? r.pick(P.poster[1]) : null;
  const plant = chance(P.plant[0]) ? r.pick(P.plant[1]) : null;
  let corner = r.pick(P.corner);
  if (corner === 'plant' && !plant) corner = null;
  // The plant stands in the corner when it's free for it, else on the sill.
  const plantSpot = !plant ? null : corner === 'plant' ? 'floor' : 'sill';
  if (corner === 'plant') corner = null;

  const wallPiece = r.pick(P.wallPiece);
  let clock = null;
  if (chance(P.clock[0])) {
    const kind = r.pick(P.clock[1]);
    const wide = kind === 'digital';
    // Over the chair, in the corner — clear of anything tall there and, for
    // a wide one, of what hangs over the desk — or over a bare bed.
    const spots = [wide ? 'chairWide' : 'chair'];
    if (corner !== 'bookcase' && corner !== 'guitar' && !(wide && wallPiece)) spots.push(wide ? 'cornerWide' : 'corner');
    if (!poster) spots.push('bed');
    clock = { kind, spot: r.pick(spots), frame: r.pick(['#3a3a46', '#8a5a3a', '#c0392b']) };
    Object.assign(clock, CLOCK_SPOTS[clock.spot]);
  }
  // A wide clock over the chair pushes what hangs over the desk to the right.
  const wallShift = wallPiece && clock && clock.spot === 'chairWide' ? 6 : 0;

  const touches = {};
  for (const [name, p] of Object.entries(P.touches)) touches[name] = chance(p);
  // The windowsill holds the tenant's plant, or else maybe a little one.
  if (plantSpot === 'sill') touches.sillPlant = false;

  return {
    personality,
    wall: r.pick(P.walls),
    pattern: r.pick(P.patterns),
    floor: FLOORS[P.floor],
    window: r.pick(P.window),
    curtain: r.pick(P.curtains),
    blanket: r.pick(P.blankets),
    poster,
    clock,
    plant,
    plantSpot,
    corner,
    wallPiece,
    wallShift,
    rug: touches.rug ? r.pick(P.rugs || RUGS) : null,
    touches,
    desk,
    light: r.pick(P.lights),
    hat: r.pick(P.hats),
  };
}
