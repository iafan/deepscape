// The drawing primitives every part of the scene shares: a painter that fills
// whole art pixels on the low-resolution canvas, a 3×5 pixel font, colors and
// seeded randomness.
//
// Lighting works by tinting: the painter multiplies every color it fills by
// its current tint (night blue outside, lamp-warm in a lit room), except while
// drawing something `emissive` — a lamp, a screen, a neon tube — which keeps
// its own color in the dark.

const rgbCache = new Map();

export function rgb(hex) {
  let c = rgbCache.get(hex);
  if (!c) {
    const n = parseInt(hex.slice(1), 16);
    c = [(n >> 16) & 255, (n >> 8) & 255, n & 255];
    rgbCache.set(hex, c);
  }
  return c;
}

export function hex([r, g, b]) {
  const h = v => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0');
  return `#${h(r)}${h(g)}${h(b)}`;
}

export function mix(a, b, t) {
  const x = rgb(a), y = rgb(b);
  return hex([x[0] + (y[0] - x[0]) * t, x[1] + (y[1] - x[1]) * t, x[2] + (y[2] - x[2]) * t]);
}

export const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
export const smoothstep = (a, b, v) => {
  const t = clamp((v - a) / (b - a), 0, 1);
  return t * t * (3 - 2 * t);
};

// FNV-1a, for seeding a tenant's looks from its key.
export function hash(str) {
  let h = 2166136261;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

// mulberry32: a small seeded generator, so a tenant's room, a day's weather or
// the skyline come out the same on every load.
export function rng(seed) {
  let a = seed >>> 0;
  const next = () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  next.int = (lo, hi) => lo + Math.floor(next() * (hi - lo + 1));
  next.pick = list => list[Math.floor(next() * list.length)];
  return next;
}

// Unseeded helpers for the moment-to-moment randomness of animation.
export const rand = (lo, hi) => lo + Math.random() * (hi - lo);
export const chance = p => Math.random() < p;
export const pick = list => list[Math.floor(Math.random() * list.length)];
export function weighted(entries) {
  let total = 0;
  for (const [, w] of entries) total += w;
  let r = Math.random() * total;
  for (const [value, w] of entries) {
    if ((r -= w) < 0) return value;
  }
  return entries[entries.length - 1][0];
}

// 3×5 glyphs, rows top to bottom, '1' for a lit pixel. Letters only come in
// upper case, as on an old arcade cabinet; text is upper-cased to match.
const GLYPHS = {
  A: '010101111101101', B: '110101110101110', C: '011100100100011', D: '110101101101110',
  E: '111100110100111', F: '111100110100100', G: '011100101101011', H: '101101111101101',
  I: '111010010010111', J: '001001001101010', K: '101101110101101', L: '100100100100111',
  M: '101111111101101', N: '110101101101101', O: '010101101101010', P: '110101110100100',
  Q: '010101101110011', R: '110101110101101', S: '011100010001110', T: '111010010010010',
  U: '101101101101111', V: '101101101101010', W: '101101111111101', X: '101101010101101',
  Y: '101101010010010', Z: '111001010100111',
  0: '111101101101111', 1: '010110010010111', 2: '110001010100111', 3: '110001010001110',
  4: '101101111001001', 5: '111100110001110', 6: '011100111101111', 7: '111001010010010',
  8: '111101111101111', 9: '111101111001110',
  '-': '000000111000000', '.': '000000000000010', ':': '000010000010000', '!': '010010010000010',
  '?': '110001010000010', '/': '001001010100100', '_': '000000000000111', "'": '010010000000000',
  '#': '101111101111101', '@': '010101111100011', '+': '000010111010000', '(': '010100100100010',
  ')': '010001001001010', ',': '000000000010100', '&': '010101010101011', '%': '101001010100101',
  '*': '000101010101000', '=': '000111000111000', '<': '001010100010001', '>': '100010001010100',
  '[': '110100100100110', ']': '011001001001011', '"': '101101000000000', ' ': '000000000000000',
};

export const FONT_W = 4; // glyph plus one pixel of spacing

export function textWidth(str) {
  return str.length * FONT_W - (str.length ? 1 : 0);
}

// The longest prefix of `str` that fits in `width` pixels, with an ellipsis-
// like ".." when it had to be cut.
export function fitText(str, width) {
  const max = Math.floor((width + 1) / FONT_W);
  if (str.length <= max) return str;
  return max <= 2 ? str.slice(0, max) : str.slice(0, max - 2) + '..';
}

export class Painter {
  constructor(ctx) {
    this.ctx = ctx;
    this.ox = 0;
    this.oy = 0;
    this.tint = null;
    this.tintKey = '';
    this.cache = new Map(); // tint and fade key → (hex → css color)
    this.fade = null;
    this.fadeKey = '';
    this.lit = false;
    this.zoomed = null; // { s, x, y }, see zoom
  }

  // Sets the light everything after it is drawn in: [r, g, b] multipliers in
  // 0…1, or null for full light.
  setTint(tint) {
    this.tint = tint;
    this.tintKey = tint ? tint.map(v => Math.round(v * 64)).join(',') : '';
  }

  // Washes every color after it out toward `toward` by `amount` (0…1), so a
  // backdrop recedes behind what stands in front of it; null for none.
  setFade(toward, amount) {
    this.fade = toward && amount > 0 ? { to: rgb(toward), amount } : null;
    this.fadeKey = this.fade ? `${toward}/${Math.round(amount * 64)}` : '';
  }

  // Runs `draw` without the fade, for the characters in front of a backdrop.
  vivid(draw) {
    const { fade, fadeKey } = this;
    this.fade = null;
    this.fadeKey = '';
    draw();
    this.fade = fade;
    this.fadeKey = fadeKey;
  }

  // Runs `draw` with tinting off, for what gives off its own light.
  emissive(draw) {
    const was = this.lit;
    this.lit = true;
    draw();
    this.lit = was;
  }

  // Runs `draw` scaled up `s` times about (x, y), each of its pixels an
  // s×s block — for a figure drawn bigger than its sprite, standing where
  // it stood.
  zoom(s, x, y, draw) {
    const was = this.zoomed;
    this.zoomed = { s, x: Math.round(x + this.ox), y: Math.round(y + this.oy) };
    draw();
    this.zoomed = was;
  }

  // Runs `draw` translated by (x, y).
  at(x, y, draw) {
    this.ox += x;
    this.oy += y;
    draw();
    this.ox -= x;
    this.oy -= y;
  }

  // Runs `draw` with everything outside the rectangle left untouched.
  clip(x, y, w, h, draw) {
    const ctx = this.ctx;
    ctx.save();
    ctx.beginPath();
    ctx.rect(Math.round(x + this.ox), Math.round(y + this.oy), w, h);
    ctx.clip();
    draw();
    ctx.restore();
  }

  alpha(a, draw) {
    const was = this.ctx.globalAlpha;
    this.ctx.globalAlpha = was * a;
    draw();
    this.ctx.globalAlpha = was;
  }

  // Runs `draw` adding light to what is below (lamp cones, glows).
  glow(a, draw) {
    const ctx = this.ctx, op = ctx.globalCompositeOperation;
    ctx.globalCompositeOperation = 'lighter';
    this.alpha(a, () => this.emissive(draw));
    ctx.globalCompositeOperation = op;
  }

  // Light sources keep their own color; everything else is faded, then tinted.
  color(c) {
    if (this.lit || (!this.tint && !this.fade)) return c;
    const key = `${this.tintKey}|${this.fadeKey}`;
    let table = this.cache.get(key);
    if (!table) {
      if (this.cache.size > 96) this.cache.clear();
      table = new Map();
      this.cache.set(key, table);
    }
    let css = table.get(c);
    if (!css) {
      let [r, g, b] = rgb(c);
      if (this.fade) {
        const { to, amount } = this.fade;
        r += (to[0] - r) * amount; g += (to[1] - g) * amount; b += (to[2] - b) * amount;
      }
      const t = this.tint || [1, 1, 1];
      css = `rgb(${Math.round(r * t[0])},${Math.round(g * t[1])},${Math.round(b * t[2])})`;
      table.set(c, css);
    }
    return css;
  }

  rect(x, y, w, h, c) {
    if (w <= 0 || h <= 0) return;
    x = Math.round(x + this.ox);
    y = Math.round(y + this.oy);
    w = Math.round(w);
    h = Math.round(h);
    const z = this.zoomed;
    if (z) {
      x = z.x + (x - z.x) * z.s;
      y = z.y + (y - z.y) * z.s;
      w *= z.s;
      h *= z.s;
    }
    if (this.shapes) {
      this.shapes.push({ x, y, w, h, c, lit: this.lit });
      return;
    }
    this.ctx.fillStyle = this.color(c);
    this.ctx.fillRect(x, y, w, h);
  }

  // Runs `draw` with a one-pixel border of `color` around everything it
  // fills, so a figure — limbs, hat and all — stays clear of whatever is
  // behind it. What `draw` fills is collected, outlined, then drawn on top.
  outlined(color, draw) {
    const shapes = [];
    const was = this.shapes;
    this.shapes = shapes;
    draw();
    this.shapes = was;
    const lit = this.lit;
    this.ctx.fillStyle = this.color(color);
    for (const s of shapes) this.ctx.fillRect(s.x - 1, s.y - 1, s.w + 2, s.h + 2);
    for (const s of shapes) {
      this.lit = s.lit;
      this.ctx.fillStyle = this.color(s.c);
      this.ctx.fillRect(s.x, s.y, s.w, s.h);
    }
    this.lit = lit;
  }

  px(x, y, c) {
    this.rect(x, y, 1, 1, c);
  }

  // A sprite from rows of characters, each mapped to a color by `palette`;
  // '.' and unmapped characters are transparent. `flip` mirrors it.
  sprite(rows, x, y, palette, flip = false) {
    const w = rows[0].length;
    for (let j = 0; j < rows.length; j++) {
      const row = rows[j];
      // Runs of one color fill as one rectangle.
      let i = 0;
      while (i < w) {
        const ch = row[flip ? w - 1 - i : i];
        let n = 1;
        while (i + n < w && row[flip ? w - 1 - i - n : i + n] === ch) n++;
        const c = palette[ch];
        if (c) this.rect(x + i, y + j, n, 1, c);
        i += n;
      }
    }
  }

  // Draws `str` in the 3×5 font with its top-left at (x, y); returns its width.
  text(str, x, y, c) {
    str = String(str).toUpperCase();
    for (let k = 0; k < str.length; k++) {
      const g = GLYPHS[str[k]] || GLYPHS['?'];
      for (let j = 0; j < 5; j++) {
        // Horizontal runs within a glyph row.
        let i = 0;
        while (i < 3) {
          if (g[j * 3 + i] !== '1') { i++; continue; }
          let n = 1;
          while (i + n < 3 && g[j * 3 + i + n] === '1') n++;
          this.rect(x + k * FONT_W + i, y + j, n, 1, c);
          i += n;
        }
      }
    }
    return textWidth(str);
  }

  // A dithered fill: every other pixel, checkerboard — the era's way to blend
  // two colors without a palette entry for the mix.
  dither(x, y, w, h, c, phase = 0) {
    for (let j = 0; j < h; j++) {
      for (let i = (j + phase + Math.round(x + y + this.ox + this.oy)) & 1; i < w; i += 2) this.rect(x + i, y + j, 1, 1, c);
    }
  }
}

// An offscreen canvas for a part of the scene that changes rarely (the sky's
// gradient, the skyline, the brickwork): drawn again only when its key changes.
export class Layer {
  constructor() {
    this.canvas = document.createElement('canvas');
    this.painter = new Painter(this.canvas.getContext('2d'));
    this.key = null;
  }

  render(key, w, h, draw) {
    if (key !== this.key || this.canvas.width !== w || this.canvas.height !== h) {
      this.canvas.width = w;
      this.canvas.height = h;
      this.painter.ctx.clearRect(0, 0, w, h);
      this.painter.setTint(null);
      draw(this.painter);
      this.key = key;
    }
    return this.canvas;
  }
}
