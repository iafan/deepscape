// What a tenant decorates its room with (see personality.js): the picture
// over the bed, the clock, a piece on the wall over the desk, something in
// the corner, and the touches some rooms have — a rug, fairy lights, neon
// strips, hanging and windowsill plants, a plush on the bed. Room
// coordinates, as in room.js.
import { mix } from './pixel.js';
import { FLOOR_Y } from './layout.js';

// --- The picture over the bed --------------------------------------------

const POSTER_ART = {
  mountain: (p, x, y) => {
    p.rect(x, y, 10, 8, '#8fd0f0');
    p.rect(x + 1, y + 5, 8, 3, '#4f7a5a'); p.rect(x + 3, y + 3, 3, 2, '#6f8a9a'); p.rect(x + 4, y + 2, 1, 1, '#ffffff');
    p.rect(x + 6, y + 4, 3, 1, '#6f8a9a');
  },
  sunset: (p, x, y) => {
    p.rect(x, y, 10, 4, '#f29a62'); p.rect(x, y + 4, 10, 4, '#3a4a8a');
    p.rect(x + 3, y + 2, 4, 2, '#ffe07a'); p.rect(x + 2, y + 5, 6, 1, '#f2b06a');
  },
  // Claude's spark.
  spark: (p, x, y) => {
    p.rect(x, y, 10, 8, '#f6efe2');
    const c = '#d97757';
    p.rect(x + 4, y + 1, 2, 6, c); p.rect(x + 2, y + 3, 6, 2, c);
    p.px(x + 2, y + 1, c); p.px(x + 7, y + 1, c); p.px(x + 2, y + 6, c); p.px(x + 7, y + 6, c);
  },
  cat: (p, x, y) => {
    p.rect(x, y, 10, 8, '#ffd8a8');
    p.rect(x + 3, y + 3, 5, 4, '#2a2a2a'); p.px(x + 3, y + 2, '#2a2a2a'); p.px(x + 7, y + 2, '#2a2a2a');
    p.px(x + 4, y + 4, '#ffe066'); p.px(x + 6, y + 4, '#ffe066');
  },
  wave: (p, x, y) => {
    p.rect(x, y, 10, 8, '#e9f4f6');
    p.rect(x, y + 5, 10, 3, '#2f6fb0'); p.rect(x + 2, y + 3, 4, 2, '#2f6fb0'); p.px(x + 5, y + 2, '#ffffff'); p.px(x + 6, y + 3, '#ffffff');
  },
  // A single brush stroke, for a room that wants almost nothing.
  line: (p, x, y) => {
    p.rect(x, y, 10, 8, '#f8f8f4');
    p.rect(x + 2, y + 5, 6, 1, '#2a2a2a'); p.px(x + 7, y + 4, '#2a2a2a');
  },
  car: (p, x, y) => {
    p.rect(x, y, 10, 8, '#f2c94c');
    p.rect(x + 1, y + 4, 8, 2, '#d8342a'); p.rect(x + 3, y + 3, 4, 1, '#d8342a'); p.px(x + 4, y + 3, '#9ad0f0');
    p.px(x + 2, y + 6, '#1a1a1e'); p.px(x + 7, y + 6, '#1a1a1e');
    p.rect(x, y + 1, 10, 1, '#1a1a1e');
  },
  heart: (p, x, y) => {
    p.rect(x, y, 10, 8, '#fff0f5');
    const c = '#ff5c8a';
    p.rect(x + 2, y + 2, 2, 1, c); p.rect(x + 6, y + 2, 2, 1, c);
    p.rect(x + 1, y + 3, 8, 2, c); p.rect(x + 2, y + 5, 6, 1, c); p.rect(x + 4, y + 6, 2, 1, c);
  },
  neon: (p, x, y) => {
    p.rect(x, y, 10, 8, '#0e0a1a');
    p.emissive(() => {
      p.rect(x + 1, y + 2, 8, 1, '#ff4fd8'); p.rect(x + 2, y + 4, 5, 1, '#4fe3ff'); p.rect(x + 4, y + 6, 5, 1, '#ff4fd8');
    });
  },
  planet: (p, x, y) => {
    p.rect(x, y, 10, 8, '#0e1430');
    p.rect(x + 3, y + 2, 4, 4, '#e8a85a'); p.rect(x + 4, y + 1, 2, 6, '#e8a85a');
    p.rect(x + 1, y + 4, 8, 1, '#f4e3b5');
    p.px(x + 1, y + 1, '#ffffff'); p.px(x + 8, y + 6, '#ffffff');
  },
  map: (p, x, y) => {
    p.rect(x, y, 10, 8, '#e8dcb0');
    p.rect(x + 1, y + 2, 3, 3, '#7aa86a'); p.rect(x + 5, y + 1, 4, 2, '#7aa86a'); p.rect(x + 6, y + 4, 2, 3, '#7aa86a');
    p.px(x + 7, y + 5, '#c0392b');
  },
  band: (p, x, y) => {
    p.rect(x, y, 10, 8, '#1a1a1e');
    p.text('ROK', x, y + 1, '#ff5c5c');
    p.rect(x + 1, y + 7, 8, 1, '#f2c94c');
  },
};

export function drawPoster(p, kind) {
  p.rect(23, 7, 12, 10, '#3b2f2a');
  POSTER_ART[kind](p, 24, 8);
}

// --- The clock -----------------------------------------------------------

// "12:00", for a digital clock's face.
const DIGITS = [
  '1.111...111.111',
  '1...1.1.1.1.1.1',
  '1.111...1.1.1.1',
  '1.1...1.1.1.1.1',
  '1.111...111.111',
];

// A clock centered at (clock.x, clock.y): a round analog one telling the
// real time, or a little digital one — a dark box glowing with a time, just
// a picture of one.
export function drawClock(p, clock, now) {
  const { x: cx, y: cy } = clock;
  if (clock.kind === 'digital') {
    p.rect(cx - 8, cy - 3, 17, 7, '#15121c');
    p.emissive(() => p.sprite(DIGITS, cx - 7, cy - 2, { 1: '#ff4a6a' }));
    return;
  }
  p.rect(cx - 2, cy - 3, 5, 7, clock.frame);
  p.rect(cx - 3, cy - 2, 7, 5, clock.frame);
  p.rect(cx - 2, cy - 2, 5, 5, '#fbf7ee');
  const hand = (frac, len, c) => {
    const a = frac * 2 * Math.PI;
    for (let r = 1; r <= len; r++) p.px(cx + Math.round(Math.sin(a) * r), cy - Math.round(Math.cos(a) * r), c);
  };
  const h = now.getHours() % 12, m = now.getMinutes();
  hand(m / 60, 2, '#2a2433');
  hand((h + m / 60) / 12, 1, '#c0392b');
  p.px(cx, cy, '#2a2433');
}

// --- On the wall over the desk -------------------------------------------

// Something hung high on the wall over the desk, above any monitor; `lamp`
// (0…1) is how bright the room's lights are, for what glows.
export function drawWallPiece(p, kind, lamp) {
  switch (kind) {
    case 'photos':
      for (const [x, y, c] of [[86, 3, '#8fd0f0'], [93, 5, '#f2b06a'], [100, 2, '#7ee081']]) {
        p.rect(x, y, 6, 5, '#f6f1e3'); p.rect(x + 1, y + 1, 4, 3, c);
      }
      break;
    case 'neonSign':
      p.emissive(() => p.alpha(0.45 + 0.55 * lamp, () => p.text('</>', 90, 4, '#ff4fd8')));
      p.glow(0.1 + 0.15 * lamp, () => p.rect(87, 2, 17, 9, '#ff4fd8'));
      break;
    case 'heartFrame':
      p.rect(91, 2, 11, 9, '#f6f1e3');
      p.rect(93, 4, 2, 1, '#ff5c8a'); p.rect(97, 4, 2, 1, '#ff5c8a');
      p.rect(92, 5, 8, 2, '#ff5c8a'); p.rect(93, 7, 6, 1, '#ff5c8a'); p.rect(95, 8, 2, 1, '#ff5c8a');
      break;
    case 'plate':
      // A license plate: yellow, framed, bolted on, black letters.
      p.rect(89, 3, 17, 9, '#1a1a1e');
      p.rect(90, 4, 15, 7, '#f2c94c');
      p.px(91, 5, '#8a7a3a'); p.px(103, 5, '#8a7a3a');
      p.text('V8', 94, 5, '#1a1a1e');
      break;
    case 'diploma':
      p.rect(90, 2, 13, 9, '#5a3d27');
      p.rect(91, 3, 11, 7, '#f4ecd0');
      p.rect(93, 5, 7, 1, '#8a7a5a'); p.rect(94, 7, 5, 1, '#8a7a5a');
      p.px(100, 8, '#c0392b');
      break;
    case 'rocket':
      p.rect(91, 2, 12, 9, '#0e1430');
      p.rect(96, 3, 2, 5, '#e8e8f0'); p.px(96, 2, '#d84a3a'); p.px(97, 2, '#d84a3a');
      p.px(95, 7, '#d84a3a'); p.px(98, 7, '#d84a3a');
      p.emissive(() => p.px(96, 9, '#ffb020'));
      break;
    case 'vinyl':
      for (const x of [87, 96]) {
        p.rect(x + 1, 2, 6, 8, '#1a1a1e'); p.rect(x, 3, 8, 6, '#1a1a1e');
        p.rect(x + 3, 5, 2, 2, x === 87 ? '#ff5c5c' : '#f2c94c');
      }
      break;
  }
}

// --- In the corner -------------------------------------------------------

// Something standing in the room's right corner, in place of the plant.
export function drawCorner(p, kind) {
  const f = FLOOR_Y;
  switch (kind) {
    case 'tire':
      p.rect(111, f - 9, 7, 9, '#1e1e22'); p.rect(110, f - 8, 9, 7, '#1e1e22');
      p.rect(113, f - 6, 3, 3, '#8a8f99');
      break;
    case 'cone':
      p.rect(113, f - 8, 2, 2, '#ff7a1a'); p.rect(112, f - 6, 4, 2, '#f4f1e8'); p.rect(112, f - 4, 4, 3, '#ff7a1a');
      p.rect(110, f - 1, 8, 1, '#ff7a1a');
      break;
    case 'bookcase': {
      p.rect(109, 9, 10, f - 9, '#5a3d27');
      const colors = ['#c0392b', '#2c6fb0', '#3f9a4a', '#f2b33a', '#8e44ad', '#e8dcc0'];
      for (let shelf = 0; shelf < 4; shelf++) {
        const y = 10 + shelf * 7;
        for (let i = 0; i < 4; i++) {
          const h = 4 + ((shelf + i) % 2);
          p.rect(110 + i * 2, y + 6 - h, 2, h, colors[(shelf * 3 + i) % colors.length]);
        }
        p.rect(109, y + 6, 10, 1, '#3a2818');
      }
      break;
    }
    case 'guitar':
      p.rect(114, 8, 1, 14, '#5a3d27');
      p.rect(113, 6, 3, 2, '#2a2a2a');
      p.rect(111, 22, 7, 7, '#c0603a'); p.rect(112, 20, 5, 2, '#c0603a'); p.rect(112, 29, 5, 2, '#c0603a');
      p.rect(113, 24, 3, 2, '#2a1a10');
      p.rect(112, 31, 1, f - 31, '#3a3a40'); p.rect(116, 31, 1, f - 31, '#3a3a40');
      break;
    case 'speaker':
      p.rect(110, f - 16, 8, 16, '#1e1e24');
      p.rect(112, f - 14, 4, 4, '#3a3a44'); p.px(113, f - 13, '#6a6a78');
      p.rect(111, f - 8, 6, 6, '#3a3a44'); p.rect(113, f - 6, 2, 2, '#6a6a78');
      break;
    case 'telescope':
      p.rect(110, f - 12, 1, 12, '#3a3a40'); p.rect(114, f - 12, 1, 12, '#3a3a40'); p.rect(112, f - 12, 1, 12, '#3a3a40');
      p.rect(110, f - 17, 8, 3, '#e8e8f0'); p.rect(110, f - 18, 2, 5, '#c8c8d4');
      p.px(117, f - 16, '#3a3a40');
      break;
  }
}

// --- Touches -------------------------------------------------------------

// A rug on the floor in the middle of the room.
export function drawRug(p, color) {
  p.rect(46, FLOOR_Y - 1, 26, 2, color);
  p.rect(46, FLOOR_Y - 1, 26, 1, mix(color, '#ffffff', 0.2));
  for (let x = 46; x < 72; x += 2) p.px(x, FLOOR_Y + 1, mix(color, '#ffffff', 0.4));
}

// A string of fairy lights along the ceiling, lit with the room's lights.
export function drawFairyLights(p, lamp) {
  const colors = ['#ffd27a', '#ff9ac0', '#fff0b8'];
  for (let x = 4, i = 0; x < 116; x += 6, i++) {
    const y = 3 + (i % 2);
    p.px(x - 3, y - 1, '#6a5a48'); p.px(x - 1, y, '#6a5a48');
    p.emissive(() => p.px(x, y + 1, mix('#8a7a6a', colors[i % 3], 0.3 + 0.7 * lamp)));
  }
  if (lamp > 0.05) p.glow(0.06 * lamp, () => p.rect(0, 2, 120, 6, '#ffc890'));
}

// Neon strips along the ceiling and the baseboard, cyan and magenta.
export function drawNeonStrips(p, lamp) {
  const level = 0.35 + 0.65 * lamp;
  p.emissive(() => p.alpha(level, () => {
    p.rect(0, 2, 120, 1, '#4fe3ff');
    p.rect(0, FLOOR_Y - 3, 120, 1, '#ff4fd8');
  }));
  p.glow(0.14 * level, () => {
    p.rect(0, 2, 120, 4, '#4fe3ff');
    p.rect(0, FLOOR_Y - 6, 120, 4, '#ff4fd8');
  });
}

// A plant in a pot hanging from the ceiling between the bed and the window.
export function drawHangingPlant(p, t) {
  const sway = Math.sin(t * 0.6) > 0.5 ? 1 : 0, x = 39;
  p.rect(x, 0, 1, 7, '#8a7a5a');
  p.rect(x - 2, 7, 5, 3, '#c0603a');
  const green = '#3f9a4a', light = '#5cc46a';
  p.rect(x - 3 + sway, 10, 1, 5, green); p.rect(x, 10, 1, 7, light); p.rect(x + 3 - sway, 10, 1, 4, green);
  p.px(x - 4 + sway, 14, light); p.px(x + 4 - sway, 13, light);
}

// A small potted plant on the windowsill — a fixed one, not the tenant's.
export function drawSillPlant(p) {
  p.rect(49, 17, 4, 3, '#c0603a');
  p.rect(50, 14, 1, 3, '#3f9a4a'); p.px(49, 15, '#5cc46a'); p.px(51, 14, '#5cc46a');
}

// A plush bunny sitting at the head of the bed.
export function drawPlush(p) {
  const c = '#ffd0e0';
  p.rect(26, 26, 4, 4, c); p.rect(26, 23, 1, 3, c); p.rect(29, 23, 1, 3, c);
  p.px(27, 27, '#2a2433'); p.px(28, 27, '#2a2433'); p.px(27, 28, '#ff7aa8');
}
