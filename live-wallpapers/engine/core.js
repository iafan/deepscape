// Shared foundation for live wallpapers: math, color, randomness, the sun and
// moon model, and small SVG shape helpers. Every engine file is a classic
// script hanging off the global `Wallpaper` namespace, so a page works when
// opened straight from the file system (browsers refuse ES module imports over
// file://) as well as when served.
(() => {
  const WP = (window.Wallpaper = window.Wallpaper || { components: {}, scenes: {} });

  // Scene height in units; the width follows the window's proportions.
  const H = 1000;

  const lerp = (a, b, t) => a + (b - a) * t;
  const smooth = t => t * t * (3 - 2 * t);
  const clamp01 = t => Math.min(1, Math.max(0, t));

  // ---- Color: interpolate in OKLab so blends stay vivid instead of muddy. ----
  const toLin = c => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  const toSrgb = c => (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);
  function hexToLab(hex) {
    const n = parseInt(hex.slice(1), 16);
    const [r, g, b] = [(n >> 16) & 255, (n >> 8) & 255, n & 255].map(v => toLin(v / 255));
    const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s];
  }
  function labToHex([L, A, B]) {
    const l = (L + 0.3963377774 * A + 0.2158037573 * B) ** 3;
    const m = (L - 0.1055613458 * A - 0.0638541728 * B) ** 3;
    const s = (L - 0.0894841775 * A - 1.291485548 * B) ** 3;
    const rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s];
    return '#' + rgb.map(c => Math.round(Math.min(1, Math.max(0, toSrgb(c))) * 255).toString(16).padStart(2, '0')).join('');
  }
  const mix = (a, b, t) => labToHex(hexToLab(a).map((v, i) => v + (hexToLab(b)[i] - v) * t));
  // Drains a color's hue by t (0 = unchanged, 1 = gray) at the same lightness.
  const desaturate = (hex, t) => { const [L, A, B] = hexToLab(hex); return labToHex([L, A * (1 - t), B * (1 - t)]); };

  // A scene's palette is a list of keyframes ({ h: hour, ...fields }) starting
  // at h = 0. Returns a function of the hour that blends every field of the two
  // keyframes around it — colors in OKLab, numbers linearly, arrays per item —
  // wrapping from the last keyframe back to midnight.
  function makePalette(keyframes) {
    const frames = [...keyframes, { ...keyframes[0], h: 24 }];
    return h => {
      const i = frames.findIndex((k, idx) => h >= k.h && h < frames[idx + 1].h);
      const a = frames[i], b = frames[i + 1];
      const t = smooth((h - a.h) / (b.h - a.h));
      const blend = (x, y) => Array.isArray(x) ? x.map((v, j) => blend(v, y[j]))
        : typeof x === 'number' ? lerp(x, y, t) : mix(x, y, t);
      const out = {};
      for (const key of Object.keys(a)) if (key !== 'h') out[key] = blend(a[key], b[key]);
      return out;
    };
  }

  // ---- Deterministic randomness, so the same window size always draws the same scene. ----
  function rng(seed) {
    let s = seed % 2147483647 || 1;
    return () => ((s = (s * 16807) % 2147483647) / 2147483647);
  }
  // Smooth 1D value noise in [0, 1]; summed in octaves it gives natural-looking ridgelines.
  function noise1D(seed) {
    const r = rng(seed), lattice = Array.from({ length: 256 }, r);
    return x => {
      const i = Math.floor(x), f = x - i;
      return lerp(lattice[i & 255], lattice[(i + 1) & 255], smooth(f));
    };
  }
  function fbm(seed, octaves) {
    const layers = Array.from({ length: octaves }, (_, k) => noise1D(seed + k * 101));
    return x => {
      let sum = 0, amp = 1, norm = 0;
      layers.forEach((n, k) => { sum += n(x * 2 ** k) * amp; norm += amp; amp *= 0.5; });
      return sum / norm;
    };
  }

  // ---- Sun and moon. Scenes never draw the bodies; their light (glow, glints,
  // rim light) follows these positions. `t` runs 0→1 while the body is up,
  // `x` is its horizontal position across `width`, `edge` fades it in and out
  // at rise and set, and `alt` is its relative altitude. ----
  // Sun: rises on the left (east) at `rise` and sets on the right (west) at
  // `set` — by default 6:30 and 19:30; a scene's `sun` sets its own day.
  // Moon: crosses the night sky from sunset until half an hour before
  // sunrise, highest at `transit` (an hour of day), for scenes that follow
  // it (tides).
  function celestial(h, width, { rise = 6.5, set = 19.5 } = {}) {
    const edge = t => smooth(clamp01(Math.min(t, 1 - t) * 25));
    const st = (h - rise) / (set - rise), night = 24 - (set - rise) - 0.5;
    const mt = ((h - set + 24) % 24) / night;
    return {
      sun: { t: st, x: lerp(0.1, 0.9, clamp01(st)) * width, up: st > 0 && st < 1, edge: edge(st), alt: Math.sin(Math.PI * clamp01(st)) },
      moon: { t: mt, x: lerp(0.15, 0.85, clamp01(mt)) * width, up: mt < 1, edge: edge(mt), transit: (set + night / 2) % 24 },
    };
  }

  // Which side the light comes from, -1 far left to 1 far right: the sun by
  // day and the moon by night. Each body's pull fades to nothing as it rises
  // or sets, so the handoff between them passes through flat, directionless
  // twilight instead of jumping across the sky.
  function lightSide({ sun, moon }, width) {
    const pull = body => (body.up ? ((body.x - width / 2) / (width / 2)) * body.edge : 0);
    return pull(sun) + pull(moon);
  }

  // ---- Raster ----
  // Blurs an alpha channel (w × h values, row by row) with a few box-blur
  // passes, close to a Gaussian of about `radius` pixels; returns it. For
  // soft shapes drawn once onto a small canvas and placed as an image, which
  // turns and recolors for nothing, unlike re-blurring an SVG filter on
  // every render (see `milkyWay`, `cirrus`).
  function blurAlpha(alpha, w, h, radius, passes = 3) {
    const tmp = new Float32Array(w * h);
    const pass = (from, to, len, stride, count, step) => {
      for (let line = 0; line < count; line++) {
        const start = line * step;
        let sum = 0;
        for (let k = -radius; k <= radius; k++) sum += from[start + Math.min(len - 1, Math.max(0, k)) * stride];
        for (let i = 0; i < len; i++) {
          to[start + i * stride] = sum / (radius * 2 + 1);
          sum += from[start + Math.min(len - 1, i + radius + 1) * stride] - from[start + Math.max(0, i - radius) * stride];
        }
      }
    };
    for (let k = 0; k < passes; k++) {
      pass(alpha, tmp, w, 1, h, w);
      pass(tmp, alpha, h, w, w, 1);
    }
    return alpha;
  }

  // ---- SVG ----
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const el = (tag, attrs, parent) => {
    const e = document.createElementNS(SVG_NS, tag);
    for (const k in attrs) e.setAttribute(k, attrs[k]);
    if (parent) parent.appendChild(e);
    return e;
  };
  const setAttrs = (e, attrs) => { for (const k in attrs) e.setAttribute(k, attrs[k]); };

  // A thin sliver tapering to points at both ends, lying on y between x0 and x1
  // with thickness `t` at its fullest. Used for surf lines, wave marks and glints.
  function sliverPath(x0, x1, y, t) {
    const f = v => v.toFixed(1), xm = (x0 + x1) / 2;
    return `M${f(x0)} ${f(y)}Q${f(xm)} ${f(y - t * 0.7)} ${f(x1)} ${f(y)}Q${f(xm)} ${f(y + t * 0.9)} ${f(x0)} ${f(y)}Z`;
  }

  // Rock (sea stack, boulder): a tapered block with a slightly uneven top,
  // standing on `base` from x to x + w.
  function rockPath(x, base, w, h, rand) {
    const lean = (rand() - 0.5) * w * 0.4;
    return `M${x} ${base}L${x + w * 0.12} ${base - h * 0.7}Q${x + w * 0.3 + lean} ${base - h * 1.05} ${x + w * 0.55 + lean} ${base - h * 0.95}` +
           `Q${x + w * 0.8} ${base - h * 0.8} ${x + w * 0.88} ${base - h * 0.45}L${x + w} ${base}Z`;
  }

  WP.util = { H, lerp, smooth, clamp01, mix, desaturate, makePalette, rng, noise1D, fbm, celestial, lightSide, blurAlpha, el, setAttrs, sliverPath, rockPath };
})();
