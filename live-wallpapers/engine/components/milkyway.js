// The Milky Way: a faint, irregular glow of light dusted with extra faint
// stars that wheels with the stars through the night (see `skyTransform`).
// Night only, and only as the scene's sky clarity allows (see `skyClarity`):
// gone in hazy skies, full in pristine ones.
(() => {
  const WP = window.Wallpaper;
  const { el, rng, lerp, fbm } = WP.util;
  const f1 = v => v.toFixed(1);

  // The glow is built from stacked layers, each an irregular band with
  // wavering edges and a drifting center line, from wide and faint to narrow,
  // plus a few brighter clumps along it like star clouds. Every piece is
  // nearly transparent, so they add up to a soft core with no visible edge.
  // [half-width as a share of `across`, opacity]
  const LAYERS = [[1.5, 0.008], [1.15, 0.01], [0.85, 0.011], [0.6, 0.012], [0.4, 0.012], [0.22, 0.012]];

  // At midnight the band rises at an angle from `start` [share of width,
  // units above the horizon] to `end` [share of width, share of the horizon
  // height from the top]; `across` is its nominal half-width. It runs `reach`
  // units past both ends so it stays covered through the night's turn, and
  // fades out upward through a mask fixed to the screen, leaving the top of
  // the sky calm.
  const GLOW = [200, 208, 255];

  // Draws the glow blurred so its layers' wavering edges melt into one soft
  // haze. It is rendered once, at 1/SCALE resolution, onto a small canvas and
  // blurred there, then placed as an image that turns with the sky: the
  // upscaling softens it further, and turning an image costs next to nothing,
  // unlike re-blurring a vector filter on every turn. It is drawn BOOST times
  // stronger and shown at 1/BOOST opacity, so its faint alpha keeps enough
  // precision not to band. Pieces marked `erase` cut into what is drawn
  // before them instead, for dust lanes.
  const SCALE = 8, BOOST = 8;
  function drawGlow(pieces, blurUnits, parent) {
    const xs = pieces.flatMap(([pts]) => pts.map(p => p[0])), ys = pieces.flatMap(([pts]) => pts.map(p => p[1]));
    const pad = blurUnits * 3, minX = Math.min(...xs) - pad, minY = Math.min(...ys) - pad;
    const w = Math.ceil((Math.max(...xs) + pad - minX) / SCALE), h = Math.ceil((Math.max(...ys) + pad - minY) / SCALE);
    const canvas = document.createElement('canvas'), g2d = canvas.getContext('2d');
    canvas.width = w;
    canvas.height = h;
    for (const [pts, opacity, erase] of pieces) {
      g2d.globalCompositeOperation = erase ? 'destination-out' : 'source-over';
      g2d.fillStyle = `rgba(${GLOW}, ${Math.min(1, opacity * BOOST)})`;
      g2d.beginPath();
      pts.forEach(([x, y], i) => (i ? g2d.lineTo : g2d.moveTo).call(g2d, (x - minX) / SCALE, (y - minY) / SCALE));
      g2d.fill();
    }
    // Blur the alpha with a few box passes (close to a Gaussian); the color
    // is one tint, so it is simply set throughout afterwards.
    const img = g2d.getImageData(0, 0, w, h), px = img.data, radius = Math.max(1, Math.round(blurUnits / SCALE));
    let alpha = new Float32Array(w * h), tmp = new Float32Array(w * h);
    for (let i = 0; i < w * h; i++) alpha[i] = px[i * 4 + 3];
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
    for (let k = 0; k < 3; k++) {
      pass(alpha, tmp, w, 1, h, w);
      pass(tmp, alpha, h, w, w, 1);
    }
    for (let i = 0; i < w * h; i++) {
      px[i * 4] = GLOW[0]; px[i * 4 + 1] = GLOW[1]; px[i * 4 + 2] = GLOW[2]; px[i * 4 + 3] = alpha[i];
    }
    g2d.putImageData(img, 0, 0);
    el('image', { href: canvas.toDataURL('image/png'), x: f1(minX), y: f1(minY), width: w * SCALE, height: h * SCALE,
                  preserveAspectRatio: 'none', opacity: (1 / BOOST).toFixed(3) }, parent);
  }

  WP.components.milkyWay = ({ start = [-0.1, 30], end = [1.1, 0.34], across = 70, reach = 1400, seed = 91 } = {}) => {
    let group, wheel, layout, clarity;
    return {
      build(ctx) {
        layout = ctx.layout;
        clarity = WP.util.skyClarity(layout);
        group = null;
        if (!clarity.milkyWay) return;   // too hazy to show at all: build nothing
        // A pristine sky shows the band stronger, higher up the sky, split
        // by dark dust lanes and thick with its own faint stars.
        const { pristine } = clarity, strength = lerp(1, 2.2, pristine);
        const { W, horizon } = layout;
        const [ax, ay, bx, by] = [start[0] * W, horizon - start[1], end[0] * W, horizon * end[1]];
        const axis = Math.hypot(bx - ax, by - ay), ux = (bx - ax) / axis, uy = (by - ay) / axis;
        const [x0, y0] = [ax - ux * reach, ay - uy * reach], length = axis + reach * 2;
        const nx = -uy, ny = ux;
        const at = (s, off) => [x0 + ux * s + nx * off, y0 + uy * s + ny * off];

        // Mask: full strength near the horizon, fading to nothing by the upper
        // quarter of the sky — or, in a pristine sky, still faintly there at
        // the top.
        const top = Math.round(pristine * 0.4 * 255).toString(16).padStart(2, '0');
        const fade = el('linearGradient', { id: ctx.id('fade'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: f1(horizon * lerp(0.22, 0.05, pristine)), x2: 0, y2: f1(horizon * lerp(0.7, 0.5, pristine)) }, ctx.defs);
        el('stop', { offset: 0, 'stop-color': `#${top}${top}${top}` }, fade);
        el('stop', { offset: 1, 'stop-color': '#ffffff' }, fade);
        const mask = el('mask', { id: ctx.id('mask'), maskUnits: 'userSpaceOnUse', x: -10, y: -10, width: W + 20, height: horizon + 20 }, ctx.defs);
        el('rect', { x: -10, y: -10, width: W + 20, height: horizon + 20, fill: `url(#${ctx.id('fade')})` }, mask);
        group = el('g', { mask: `url(#${ctx.id('mask')})` }, ctx.layer);
        wheel = el('g', {}, group);
        const glow = [];   // [points, opacity] for every layer and clump

        const drift = fbm(seed + 1, 3);
        const center = s => (drift(s / 420) - 0.5) * across * 0.8;
        LAYERS.forEach(([share, opacity], li) => {
          const upper = fbm(seed + 10 + li * 7, 4), lower = fbm(seed + 13 + li * 7, 4);
          const top = [], bottom = [];
          for (let s = 0; s <= length; s += 20) {
            const half = across * share;
            top.push(at(s, center(s) - half * (0.55 + upper(s / 260) * 0.9)));
            bottom.push(at(s, center(s) + half * (0.55 + lower(s / 260) * 0.9)));
          }
          glow.push([[...top, ...bottom.reverse()], opacity * strength]);
        });

        const r = rng(seed);
        for (let i = 0, count = Math.round(length / lerp(260, 150, pristine)); i < count; i++) {
          const s = r() * length, rx = across * (0.4 + r() * 0.7), ry = rx * (0.35 + r() * 0.3);
          const [cx, cy] = at(s, center(s) + (r() - 0.5) * across * 0.4), lumpy = fbm(seed + 50 + i, 2), pts = [];
          for (let k = 0; k < 24; k++) {
            const a = (k / 24) * Math.PI * 2, wobble = 0.7 + lumpy(k / 4) * 0.6;
            pts.push([cx + (Math.cos(a) * rx * ux - Math.sin(a) * ry * nx) * wobble, cy + (Math.cos(a) * rx * uy - Math.sin(a) * ry * ny) * wobble]);
          }
          glow.push([pts, 0.012 * strength]);
        }
        // Dust lanes: two dark ribbons along the band, one either side of its
        // middle, pinching and breaking as their widths waver through zero.
        if (pristine) {
          [[-0.12, 0.62], [0.2, 0.45]].forEach(([offset, depth], k) => {
            const width = fbm(seed + 70 + k * 5, 3), wander = fbm(seed + 73 + k * 5, 3);
            let run = [];
            const flush = () => {
              if (run.length > 1) glow.push([[...run.map(q => q[0]), ...run.map(q => q[1]).reverse()], depth * pristine / BOOST, true]);
              run = [];
            };
            for (let s = 0; s <= length; s += 20) {
              const half = across * 0.3 * (width(s / 300) - 0.35);
              if (half <= 0) { flush(); continue; }
              const mid = center(s) + across * (offset + (wander(s / 200) - 0.5) * 0.25);
              run.push([at(s, mid - half), at(s, mid + half)]);
            }
            flush();
          });
        }
        drawGlow(glow, across * 0.22, wheel);

        // Star dust along the band, kept only where bright enough for the sky.
        const dust = WP.util.starDots({
          size: b => 0.35 + b * (0.45 + 0.2 * pristine),
          opacity: b => (0.2 + b * 0.6) * clarity.dim,
        });
        for (let i = 0, count = Math.round(length * 0.55 * (1 + 3 * pristine)); i < count; i++) {
          const s = r() * length, off = center(s) + (r() + r() + r() - 1.5) * across * 0.6;
          const [x, y] = at(s, off), brightness = r();
          if (brightness < clarity.faintest) continue;
          dust.add(x, y, brightness);
        }
        dust.draw(wheel);
      },
      render({ p, h }) {
        if (!group) return;
        group.setAttribute('opacity', (p.stars * clarity.milkyWay).toFixed(3));
        wheel.setAttribute('transform', WP.util.skyTransform(layout, h));
      },
    };
  };
})();
