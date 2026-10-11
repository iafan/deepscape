// Everything above and behind the tower: the time of day and the light it
// casts, the sky's colors, the sun, birds, the weather and the city
// skyline. The sky itself stays plain — no moon, stars or clouds — so it
// doesn't compete with the floors.
import { Painter, mix, rgb, rng, hash, clamp, smoothstep, chance, rand } from './pixel.js';

// --- Light ---------------------------------------------------------------

// The hour (local, fractional) of solar noon, a little after 12 by the
// clock, an hour later while daylight saving time is on.
function solarNoon(now) {
  const jan = new Date(now.getFullYear(), 0, 1).getTimezoneOffset();
  const jul = new Date(now.getFullYear(), 6, 1).getTimezoneOffset();
  const dst = now.getTimezoneOffset() < Math.max(jan, jul);
  return 12.25 + (dst ? 1 : 0);
}

function dayOfYear(now) {
  return Math.floor((now - new Date(now.getFullYear(), 0, 0)) / 864e5);
}

// The light at `now`. `lighting` is the tab's setting: "clock" follows the
// sun (days long in summer and short in winter, at a mid-northern latitude),
// "theme" the window's appearance, "day" and "night" stay put.
//
//  elev     the sun's height, -1 (deep night) … 1 (noon)
//  day      0 at night … 1 in full daylight
//  dusk     how much of a sunrise or sunset glow there is, 0 … 1
//  morning  whether the glow is a sunrise
//  sun      0 … 1 across the sky while up, else null
export function lightAt(now, lighting, prefersDark) {
  const hour = now.getHours() + now.getMinutes() / 60 + now.getSeconds() / 3600;
  let elev, sun = null;
  if (lighting === 'clock') {
    const length = 12 + 3.3 * Math.cos((2 * Math.PI * (dayOfYear(now) - 172)) / 365.25);
    const noon = solarNoon(now);
    const rise = noon - length / 2, set = noon + length / 2;
    if (hour >= rise && hour <= set) {
      sun = (hour - rise) / (set - rise);
      elev = Math.sin(Math.PI * sun);
    } else {
      const night = 24 - length;
      elev = -Math.sin((Math.PI * ((hour - set + 24) % 24)) / night);
    }
  } else {
    const night = lighting === 'night' || (lighting === 'theme' && prefersDark);
    elev = night ? -0.8 : 0.8;
    if (!night) sun = 0.36;
  }
  return {
    hour,
    elev,
    day: smoothstep(-0.14, 0.22, elev),
    dusk: 1 - clamp(Math.abs(elev) / 0.24, 0, 1),
    morning: hour < 12,
    sun,
  };
}

const lerp3 = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];

// The tint for everything outdoors: moonlit blue at night, warm at sunset,
// a little grey under rain.
export function outdoorTint(light, weather) {
  let t = lerp3([0.3, 0.35, 0.6], [1, 1, 1], light.day);
  t = lerp3(t, [t[0], t[1] * 0.74, t[2] * 0.62], light.dusk * 0.55);
  if (weather.kind === 'rain') t = t.map(v => v * 0.82);
  if (weather.kind === 'cloudy') t = t.map(v => v * 0.93);
  return t;
}

// What each way of lighting a room (Tenant.style.light) casts over all of
// it: a ceiling lamp, warm or bright, lights the whole room; a sconce or a
// desk lamp leaves it dim and warm around its own pool of light, neon strips
// dim and violet (see room.js and decor.js).
const LAMP_TINTS = {
  ceiling: [1, 0.93, 0.8],
  bright: [1, 0.99, 0.95],
  cozy: [0.66, 0.54, 0.4],
  desk: [0.58, 0.48, 0.38],
  neon: [0.62, 0.5, 0.85],
};

// The tint inside a room: what comes in through the window (darker than
// outdoors), turning into the lamp's light as `lamp` goes from 0 to 1.
export function roomTint(light, lamp, lighting) {
  const daylight = lerp3([0.17, 0.19, 0.36], [0.96, 0.96, 1], light.day);
  return lerp3(daylight, LAMP_TINTS[lighting] || LAMP_TINTS.ceiling, lamp);
}

// --- Weather -------------------------------------------------------------

// The weather for a three-hour stretch of a day, the same in every copy of
// the page: mostly fair, sometimes cloudy, now and then rain — snow in the
// winter months.
export function weatherAt(now) {
  const block = Math.floor(now.getHours() / 3);
  const seed = hash(`${now.getFullYear()}-${now.getMonth()}-${now.getDate()}-${block}`);
  const r = rng(seed);
  const winter = [11, 0, 1].includes(now.getMonth());
  const roll = r();
  const kind = roll < 0.5 ? 'clear' : roll < 0.8 ? 'cloudy' : winter ? 'snow' : 'rain';
  return { kind, seed };
}

// --- Sky -----------------------------------------------------------------

export function skyColors(light, weather) {
  let top = mix('#080b22', '#3c8de0', light.day);
  let bottom = mix('#1b2252', '#a8dcf4', light.day);
  top = mix(top, '#3d3478', light.dusk * 0.6);
  bottom = mix(bottom, light.morning ? '#f6a092' : '#f28c52', light.dusk * 0.85);
  if (weather.kind !== 'clear') {
    const grey = weather.kind === 'cloudy' ? 0.35 : 0.6;
    top = mix(top, mix('#1c2030', '#8d97a8', light.day), grey);
    bottom = mix(bottom, mix('#262a3a', '#b6bdc8', light.day), grey);
  }
  return [top, bottom];
}

// Fills the sky down to `horizon` in flat bands of color, each joined to
// the next by a dithered row pair.
export function paintSky(p, w, horizon, colors) {
  const steps = 9;
  const band = Math.max(3, Math.ceil(horizon / steps));
  for (let i = 0; i * band < horizon; i++) {
    const c = mix(colors[0], colors[1], Math.min(1, i / (steps - 1)));
    p.rect(0, i * band, w, band, c);
    if (i > 0) p.dither(0, i * band - 2, w, 2, mix(colors[0], colors[1], Math.min(1, (i - 1) / (steps - 1))));
  }
}

// The sky's moving parts, drawn over the cached gradient each frame.
export class Sky {
  constructor() {
    this.flocks = [];
    this.precip = [];
  }

  draw(p, scene, dt) {
    const { w, horizon, light } = scene;
    const arc = f => [Math.round(8 + f * (w - 16)), Math.round(horizon - 6 - Math.sin(Math.PI * f) * Math.max(4, horizon * 0.7))];
    if (light.sun !== null) {
      const [x, y] = arc(light.sun);
      const low = 1 - smoothstep(0.1, 0.45, light.elev);
      p.glow(0.18, () => { p.rect(x - 6, y - 4, 13, 9, '#ffcf6a'); p.rect(x - 4, y - 6, 9, 13, '#ffcf6a'); });
      p.emissive(() => disk(p, x, y, 3, mix('#fff2a8', '#ff7a3c', low)));
    }
    this.drawFlocks(p, scene, dt);
  }

  // Now and then a flock of birds crosses the daytime sky; around Halloween,
  // bats cross the night.
  drawFlocks(p, scene, dt) {
    const { w, horizon, light, now, t } = scene;
    const spooky = (now.getMonth() === 9 && now.getDate() >= 20) || (now.getMonth() === 10 && now.getDate() === 1);
    const bats = spooky && light.day < 0.3;
    if (this.flocks.length < 1 && (light.day > 0.5 || bats) && chance(dt / 35)) {
      const dir = chance(0.5) ? 1 : -1;
      const n = Math.floor(rand(2, 6));
      const flock = { dir, x: dir > 0 ? -20 : w + 20, y: rand(4, horizon * 0.5), speed: rand(14, 24), birds: [], bats };
      for (let i = 0; i < n; i++) flock.birds.push({ dx: -dir * i * 5 + rand(-1, 1), dy: (i % 2) * 3 + rand(-1, 1), phase: rand(0, 6) });
      this.flocks.push(flock);
    }
    for (const f of this.flocks) {
      f.x += f.dir * f.speed * dt;
      f.y += Math.sin(t * 0.8) * dt * 2;
      const c = f.bats ? '#15121c' : '#2b2f3d';
      for (const b of f.birds) {
        const x = Math.round(f.x + b.dx), y = Math.round(f.y + b.dy);
        const up = Math.sin(t * (f.bats ? 14 : 8) + b.phase) > 0;
        p.px(x, y, c);
        if (up) { p.px(x - 1, y - 1, c); p.px(x + 1, y - 1, c); }
        else { p.px(x - 1, y, c); p.px(x + 1, y, c); if (f.bats) { p.px(x - 2, y + 1, c); p.px(x + 2, y + 1, c); } }
      }
    }
    this.flocks = this.flocks.filter(f => f.x > -60 && f.x < w + 60);
  }

  // Rain or snow, in front of everything outdoors. Rooms are open to the
  // viewer, so nothing falls across them (`covered`).
  drawPrecipitation(p, scene, dt, covered) {
    const { w, h, weather, ground } = scene;
    const snow = weather.kind === 'snow', rain = weather.kind === 'rain';
    if (snow || rain) {
      const rate = (w / 100) * (rain ? 26 : 9);
      for (let n = rate * dt; n > 0; n--) {
        if (n < 1 && !chance(n)) break;
        this.precip.push({ x: rand(-10, w + 20), y: -2, vy: rain ? rand(110, 150) : rand(8, 16), phase: rand(0, 6) });
      }
    }
    const floor = Math.min(h, ground + 3);
    p.alpha(rain ? 0.55 : 0.9, () => {
      for (const d of this.precip) {
        d.y += d.vy * dt;
        d.x += rain ? -d.vy * 0.15 * dt : Math.sin(scene.t * 1.5 + d.phase) * 6 * dt;
        const x = Math.round(d.x), y = Math.round(d.y);
        if (covered(x, y)) continue;
        if (rain) p.rect(x, y, 1, 3, '#a9c4ee');
        else p.px(x, y, '#ffffff');
      }
    });
    this.precip = this.precip.filter(d => d.y < floor);
    if (this.precip.length > 1500) this.precip.splice(0, this.precip.length - 1500);
  }
}

function disk(p, cx, cy, r, c) {
  for (let y = -r; y <= r; y++) {
    const half = Math.floor(Math.sqrt(r * r + r - y * y));
    p.rect(cx - half, cy + y, half * 2 + 1, 1, c);
  }
}

// --- Skyline -------------------------------------------------------------

// The skyline's rows, far to near (`depth`: 1 far … 0 near), in art pixels:
// tower widths, heights and the gap after each (negative overlaps). The far
// row stands shoulder to shoulder; the near one is sparse, so the rows
// behind show between its towers. A room is 120 wide.
const SKYLINE_ROWS = [
  { depth: 1, w: [15, 33], h: [70, 250], gap: [-6, 6] },
  { depth: 0.55, w: [21, 45], h: [90, 340], gap: [0, 24] },
  { depth: 0.12, w: [27, 57], h: [110, 430], gap: [24, 72] },
];
// The sky height the rows' heights are sized for; a shorter one scales them.
const SKYLINE_H = 500;

// The city behind the tower: rows of towers standing in the mist — plain
// silhouettes in the spirit of Another World's opening. Their colors come
// from the sky's (`sky`: its top and horizon colors), so they sit in its
// light at any hour (`light`, see lightAt). `cssScale` is CSS pixels per art
// pixel, for blurring in blocks of a set size on screen.
//
// Sizes are in art pixels, the building's own scale, so a tall page shows
// more sky above the city rather than a few giant slabs; a sky shorter than
// SKYLINE_H scales the heights down to fit.
export function paintSkyline(p, w, horizon, sky, cssScale, light) {
  const ctx = p.ctx;
  const mist = sky[1];
  const hs = Math.min(1, horizon / SKYLINE_H);
  const one = scratch(w, horizon);
  // Farthest first, as the air between sees them: the near row a dark
  // silhouette, each farther one paler, washed toward the mist at the
  // horizon, and more out of focus, in coarse blocks up to 8×16 CSS pixels
  // for the farthest (see blurShape); the near row stays sharp. By day the
  // silhouette is a slate blue, at night near black.
  const near = mix(sky[0], '#0a0e1c', 0.55 + 0.35 * (1 - light.day));
  // The city is laid out from the page's center outward, each tower drawn
  // from its own seed (its row, side and place in the row), so a wider page
  // shows more of the same city around the same middle rather than a new one.
  const cx = Math.round(w / 2);
  SKYLINE_ROWS.forEach((row, n) => {
    const color = mix(near, mist, 0.15 + row.depth * 0.65);
    one.ctx.clearRect(0, 0, w, horizon);
    const tower = (side, i) => {
      const r = rng(hash(`skyline|${n}|${side}|${i}`));
      return { r, bw: r.int(row.w[0], row.w[1]), h: r.int(row.h[0], row.h[1]), gap: r.int(row.gap[0], row.gap[1]) };
    };
    const draw = (t, x) => drawTower(one.painter, x, t.bw, horizon - Math.round(t.h * hs), horizon, color, mist, t.r);
    // The first tower on the right straddles the middle; each after it
    // stands its gap (or overlap) further out, and the left side mirrors
    // that from the first one's left edge.
    const start = cx - rng(hash(`skyline|${n}`)).int(0, row.w[1]);
    for (let i = 0, x = start; x < w; i++) {
      const t = tower('r', i);
      draw(t, x);
      x += t.bw + t.gap;
    }
    for (let i = 0, x = start; x > 0; i++) {
      const t = tower('l', i);
      x -= t.gap + t.bw;
      draw(t, x);
    }
    if (row.depth > 0.25) {
      const bw = Math.max(1, Math.round((8 * row.depth) / cssScale));
      const bh = Math.max(1, Math.round((16 * row.depth) / cssScale));
      blurShape(one.ctx, 0, 0, w, horizon, bw, bh, color, cx);
    }
    ctx.drawImage(one.canvas, 0, 0);
  });
  // A bank of mist rising from the street, thickest at the bottom.
  const band = Math.max(2, Math.round(horizon * 0.05));
  for (let i = 0; i < 6; i++) p.alpha(0.05 + i * 0.05, () => p.rect(0, horizon - (6 - i) * band, w, band, mist));
}

// The city's light thrown up from the street onto the mist and the towers:
// a faint warm haze, fading with height, strongest at night.
export function drawCityGlow(p, w, horizon, light) {
  const strength = 0.03 + 0.09 * (1 - light.day);
  const bands = 8, band = Math.max(2, Math.round((horizon * 0.4) / bands));
  for (let i = 0; i < bands; i++) {
    p.glow(strength * (1 - i / bands), () => p.rect(0, horizon - (i + 1) * band, w, band, '#ff9a50'));
  }
}

// A canvas, kept between calls, to draw one row of towers on before it's
// blurred into the skyline.
let scratchLayer = null;
function scratch(w, h) {
  if (!scratchLayer) {
    const canvas = document.createElement('canvas');
    scratchLayer = { canvas, ctx: canvas.getContext('2d') };
    scratchLayer.painter = new Painter(scratchLayer.ctx);
  }
  if (scratchLayer.canvas.width !== w || scratchLayer.canvas.height !== h) {
    scratchLayer.canvas.width = w;
    scratchLayer.canvas.height = h;
  }
  return scratchLayer;
}

// Softens the edges of a one-color shape within the rectangle (x, y, w, h)
// the way an old game would: two passes of a box blur over its coverage, as
// wide each way as a block, then the whole of it in `color` in blocks
// `bw`×`bh` on a grid, each one of a few steps between the tower and the
// mist. Done by hand rather than with the canvas `filter`, which WebKit
// doesn't apply everywhere.
function blurShape(ctx, x, y, w, h, bw, bh, color, gx = 0) {
  const cw = ctx.canvas.width, ch = ctx.canvas.height;
  const x0 = Math.max(0, x), y0 = Math.max(0, y);
  w = Math.min(cw, x + w) - x0;
  h = Math.min(ch, y + h) - y0;
  if (w <= 0 || h <= 0) return;
  const img = ctx.getImageData(x0, y0, w, h), d = img.data;
  let a = new Float32Array(w * h), b = new Float32Array(w * h);
  for (let i = 0; i < w * h; i++) a[i] = d[i * 4 + 3];
  for (let pass = 0; pass < 2; pass++) {
    for (let row = 0; row < h; row++) {
      for (let col = 0; col < w; col++) {
        let sum = 0;
        for (let k = -bw; k <= bw; k++) sum += a[row * w + Math.min(w - 1, Math.max(0, col + k))];
        b[row * w + col] = sum / (bw * 2 + 1);
      }
    }
    for (let col = 0; col < w; col++) {
      for (let row = 0; row < h; row++) {
        let sum = 0;
        for (let k = -bh; k <= bh; k++) sum += b[Math.min(h - 1, Math.max(0, row + k)) * w + col];
        a[row * w + col] = sum / (bh * 2 + 1);
      }
    }
  }
  // Blocks on one grid, its columns lined up on `gx`, so they line up from
  // tower to tower and stay put on the towers as the page's width changes.
  const [r, g, bl] = rgb(color);
  const steps = 3;
  const ox = (((x0 - gx) % bw) + bw) % bw;
  for (let by = -(y0 % bh); by < h; by += bh) {
    for (let bx = -ox; bx < w; bx += bw) {
      const rows = [Math.max(0, by), Math.min(h, by + bh)], cols = [Math.max(0, bx), Math.min(w, bx + bw)];
      let sum = 0, n = 0;
      for (let row = rows[0]; row < rows[1]; row++) {
        for (let col = cols[0]; col < cols[1]; col++) { sum += a[row * w + col]; n++; }
      }
      const level = (Math.round((sum / n / 255) * steps) / steps) * 255;
      for (let row = rows[0]; row < rows[1]; row++) {
        for (let col = cols[0]; col < cols[1]; col++) {
          const i = (row * w + col) * 4;
          d[i] = r; d[i + 1] = g; d[i + 2] = bl; d[i + 3] = level;
        }
      }
    }
  }
  ctx.putImageData(img, x0, y0);
}

// One skyscraper from `top` down to `base`, x to x + bw: maybe stepped back
// near the top, crowned by a spire, an antenna or rooftop machinery, its
// left edge catching the sky's light.
function drawTower(p, x, bw, top, base, color, mist, r) {
  const rim = mix(color, mist, 0.35);
  let bodyTop = top, crownW = bw, crownX = x;
  if (r() < 0.45 && bw > 14) {
    const inset = r.int(2, Math.floor(bw / 4));
    const tierH = Math.round((base - top) * (0.12 + r() * 0.15));
    crownX = x + inset;
    crownW = bw - inset * 2;
    p.rect(crownX, top, crownW, tierH, color);
    p.rect(crownX, top, 1, tierH, rim);
    bodyTop = top + tierH;
  }
  p.rect(x, bodyTop, bw, base - bodyTop, color);
  p.rect(x, bodyTop, 1, base - bodyTop, rim);

  const mid = crownX + Math.floor(crownW / 2);
  const crown = r(), crownH = r.int(6, 18);
  if (crown < 0.3) {
    p.rect(mid, top - crownH, 1, crownH, color);
  } else if (crown < 0.5) {
    for (let sw = Math.max(3, Math.floor(crownW / 3)) | 1, y = top; sw >= 1; sw -= 2, y -= 2) p.rect(mid - (sw >> 1), y - 2, sw, 2, color);
  } else if (crown < 0.7) {
    p.rect(crownX + 2, top - 3, Math.max(3, Math.floor(crownW / 3)), 3, color);
  }
}
