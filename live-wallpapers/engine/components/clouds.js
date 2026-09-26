// Clouds, tinted by the palette's `cloud` [top, bottom] colors: flat distant
// cumulus and big ones seen from underneath as they pass overhead, drifting
// right to left at fixed altitudes, and high cirrus streaks that hardly move.
(() => {
  const WP = window.Wallpaper;
  const { el, rng } = WP.util;

  // Flat-bottomed cloud: a row of rounded bumps over a thin base with tapered
  // tails, centered on x = 0 with the base on y = 0 so scaling grows it in place
  // without lifting it. Everything about the outline — bump count, widths,
  // roundness, how high each valley between bumps sits, tail lengths — is drawn
  // from the seed, so each cloud has its own silhouette. Returns the path and
  // its horizontal extents at scale 1.
  function cloudShape(seed) {
    const r = rng(seed);
    r(); r(); // small seeds start with near-zero draws; skip them so shapes differ
    const bumps = 1 + Math.floor(r() * 5);
    const widths = Array.from({ length: bumps }, () => 24 + r() * 76);
    const total = widths.reduce((a, b) => a + b, 0), half = total / 2;
    const tailL = 5 + r() * 90, tailR = 5 + r() * 90;
    // Bump endpoints, right to left: the ends sit on the base, inner valleys are
    // lifted by a random amount so neighbouring bumps stack into one crown.
    const f = v => v.toFixed(1);
    let x = half, d = `M${f(-half - tailL)} 0H${f(half + tailR)}Q${f(half + tailR * 0.4)} -2 ${f(half)} -3`;
    for (let i = bumps - 1; i >= 0; i--) {
      const w = widths[i];
      x -= w;
      const y = i === 0 ? -3 : -(2 + r() * 30);
      const rx = (w / 2) * (1 + r() * 0.5), ry = rx * (0.55 + r() * 0.55);
      d += `A${f(rx)} ${f(ry)} 0 0 0 ${f(x)} ${f(y)}`;
    }
    d += `Q${f(-half - tailL * 0.4)} -1 ${f(-half - tailL)} 0Z`;
    return { d, left: half + tailL, right: half + tailR };
  }

  // Each cloud: `laps` is a whole number of crossings per day so 24:00 matches
  // 0:00 without a jump; `phase` staggers them; `above` is the height over the
  // horizon; `size` the base scale (times the layout's detail scale `s`);
  // `seed` picks the shape; `opacity` keeps overlaps reading as layered rather
  // than merged.
  WP.components.clouds = ({ clouds }) => {
    const specs = clouds.map(c => ({ ...c, shape: cloudShape(c.seed) }));
    let stops, els, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const grad = el('linearGradient', { id: ctx.id('cloud'), x1: 0, y1: 0, x2: 0, y2: 1 }, ctx.defs);
        stops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 1 }, grad)];
        ctx.layer.setAttribute('fill', `url(#${ctx.id('cloud')})`);
        els = specs.map(c => el('path', { d: c.shape.d, opacity: c.opacity }, ctx.layer));
      },
      render({ p, day }) {
        const { W, horizon: Y0, s } = layout;
        stops.forEach((st, i) => st.setAttribute('stop-color', p.cloud[i]));
        // Each cloud's size breathes on slow waves with whole-day periods, and it
        // re-enters on the right only once fully off the left edge.
        const TAU = Math.PI * 2;
        specs.forEach((c, i) => {
          const k = c.size * s * (0.8 + 0.25 * Math.sin(TAU * (2 * day + c.phase)) + 0.12 * Math.sin(TAU * (5 * day + c.phase * 3)));
          const y = Y0 - c.above;
          const span = W + (c.shape.left + c.shape.right) * k;
          const x = W + c.shape.left * k - ((c.phase + c.laps * day) % 1) * span;
          els[i].setAttribute('transform', `translate(${x.toFixed(1)} ${y.toFixed(1)}) scale(${k.toFixed(3)})`);
        });
      },
    };
  };
})();

// Overhead cumulus, seen from underneath as it passes nearly over the
// viewer: a lumpy, bubbly mass of rounded lobes whose shaded underside faces down
// at us, its rims catching the light along the top and on the sun's side,
// and a darker belly where it is thickest. Drawn as three copies of one lobe
// layout — lit, body and belly — the body and belly shrunk and, each render,
// shifted away from the light (see `lightSide`), so a crescent of lit rim
// shows; both are clipped to the lit outline, so the shift never pushes them
// out past the cloud's edge. Each cloud takes the fields of `clouds` above except `opacity`:
// this close the cloud is solid. `size` 1 is about 240 units wide.
(() => {
  const WP = window.Wallpaper;
  const { el, rng, mix, silhouette, lightSide } = WP.util;

  // Round lobes along a lumpy spine, biggest in the middle, bubbly all the
  // way round: any flattening of their bottoms reads as the cloud being
  // clipped. Returns polygons for the lit layer, the body (each lobe shrunk
  // about its center) and the belly (the middle lobes, shrunk more and
  // lowered).
  function overheadShape(seed) {
    const r = rng(seed);
    r(); r();
    const count = 9 + Math.floor(r() * 6), lobes = [];
    for (let i = 0; i < count; i++) {
      const u = (i / (count - 1) - 0.5) * 2, rx = (24 + r() * 26) * (1 - 0.45 * Math.abs(u));
      lobes.push({ cx: u * 100 + (r() - 0.5) * 24, cy: -10 - (1 - u * u) * 26 * r(), rx, ry: rx * (0.6 + r() * 0.3), mid: Math.abs(u) < 0.5 });
    }
    const oval = ({ cx, cy, rx, ry }, k, drop = 0) => Array.from({ length: 20 }, (_, i) => {
      const a = (i / 20) * Math.PI * 2;
      return [cx + Math.cos(a) * rx * k, cy + drop + Math.sin(a) * ry * k];
    });
    return {
      lit: silhouette(lobes.map(l => oval(l, 1))),
      body: silhouette(lobes.map(l => oval(l, 0.86))),
      belly: silhouette(lobes.filter(l => l.mid).map(l => oval(l, 0.6, 6))),
    };
  }

  WP.components.overheadClouds = ({ clouds }) => {
    const specs = clouds.map(c => ({ ...c, shape: overheadShape(c.seed) }));
    let layout, els;
    return {
      build(ctx) {
        layout = ctx.layout;
        els = specs.map((c, i) => {
          const g = el('g', {}, ctx.layer), clip = el('clipPath', { id: ctx.id(`outline${i}`) }, ctx.defs);
          el('path', { d: c.shape.lit }, clip);
          const lit = el('path', { d: c.shape.lit }, g);
          const inner = el('g', {}, el('g', { 'clip-path': `url(#${ctx.id(`outline${i}`)})` }, g));
          return { g, lit, inner, body: el('path', { d: c.shape.body }, inner), belly: el('path', { d: c.shape.belly }, inner) };
        });
      },
      render({ p, day, sun, moon }) {
        const { W, horizon: Y0, s } = layout, side = lightSide({ sun, moon }, W);
        const lit = mix(p.cloud[0], '#ffffff', 0.2), body = mix(p.cloud[1], p.sky[1], 0.15), belly = mix(p.cloud[1], p.sky[0], 0.3);
        const shift = `translate(${(-side * 9).toFixed(1)} 5)`;
        specs.forEach((c, i) => {
          const k = c.size * s, span = W + 280 * k;
          const x = W + 140 * k - ((c.phase + c.laps * day) % 1) * span;
          const { g, inner } = els[i];
          g.setAttribute('transform', `translate(${x.toFixed(1)} ${(Y0 - c.above).toFixed(1)}) scale(${k.toFixed(3)})`);
          inner.setAttribute('transform', shift);
          els[i].lit.setAttribute('fill', lit);
          els[i].body.setAttribute('fill', body);
          els[i].belly.setAttribute('fill', belly);
        });
      },
    };
  };
})();

// High cirrus: loose tufts of fibrous cloud far above the cumulus, like
// brush strokes — a soft, dense head spraying out into fine strands that
// fan apart, waver and sometimes curl into hooks. They stay put, and stretch
// sideways to fit the scene: each tuft's longer strands reach from its
// anchor right across to the far edge, whatever the width. Being so high,
// they catch the dawn and dusk colors strongly, and at night they stay a
// pale veil, lit by the moon and the lights below.
//
// Like the Milky Way's glow, they are drawn once per build onto a canvas at
// RES pixels per scene unit — the heads' broad strokes heavily blurred, the
// strands less — and the result, stretched back to full size (which softens
// it further), masks a rectangle in the cirrus color, so a render only
// recolors it.
//   tufts  [{ x: share of the width, above: height over the horizon,
//          length, angle (degrees, 0 = trailing right, negative tilts up),
//          curl: how far the strands bend up (+) or down (−) toward their
//          ends, as a share of the length, fan: how far they spread apart,
//          strands, width: strand thickness scale (default 1), seed,
//          opacity }]
(() => {
  const WP = window.Wallpaper;
  const { el, rng, mix, fbm, blurAlpha } = WP.util;
  // The alpha is drawn BOOST times stronger and the mask shown at 1/BOOST,
  // so faint wisps keep enough precision in 8 bits not to band; at half
  // resolution thin strands cover less of a pixel, so it is generous.
  const BOOST = 3, RES = 0.5;

  // Draws with `paint(g2d)` onto a w × h canvas and returns its alpha,
  // blurred by `radius` pixels.
  function layer(w, h, radius, paint) {
    const canvas = document.createElement('canvas'), g2d = canvas.getContext('2d');
    canvas.width = w;
    canvas.height = h;
    g2d.lineCap = 'round';
    paint(g2d);
    const px = g2d.getImageData(0, 0, w, h).data, alpha = new Float32Array(w * h);
    for (let i = 0; i < w * h; i++) alpha[i] = px[i * 4 + 3];
    return blurAlpha(alpha, w, h, radius);
  }

  WP.components.cirrus = ({ tufts }) => {
    let rect;
    return {
      build(ctx) {
        const { W, horizon } = ctx.layout, w = Math.ceil(W * RES), h = Math.ceil(horizon * RES);
        // Each tuft's strokes in its own frame: `body` broad strokes for the
        // head, `strands` fine ones. Each stroke is [points, width, opacity].
        const shapes = tufts.map(t => {
          const r = rng(t.seed);
          r(); r();
          const L = t.length, thick = t.width ?? 1, wobble = fbm(t.seed + 11, 3), body = [], strands = [];
          for (let i = 0; i < 4; i++) {
            const y0 = (r() - 0.5) * L * 0.08, len = L * (0.25 + r() * 0.25), x0 = r() * L * 0.1;
            body.push([[[x0, y0], [len * 0.5, y0 - t.curl * len * 0.3], [len, y0 - t.curl * len * 0.6]], (6 + r() * 8) * thick, 0.25]);
          }
          for (let i = 0; i < t.strands; i++) {
            const len = L * (0.35 + r() ** 0.7 * 0.65), sx = r() * L * 0.18, sy = (r() - 0.5) * L * 0.1;
            const spread = (r() - 0.5) * t.fan, bend = t.curl * (0.6 + r() * 0.8), phase = r() * 50, hook = r() < 0.3 ? (r() - 0.3) * 0.25 : 0;
            const pts = [];
            for (let k = 0; k <= 24; k++) {
              const u = k / 24;
              pts.push([sx + u * len, sy + spread * u * len - bend * u * u * len - hook * u ** 5 * len + (wobble(phase + u * 3) - 0.5) * len * 0.08 * u]);
            }
            strands.push([pts, (0.5 + r() * 1.3) * thick, 0.25 + r() * 0.45]);
          }
          return { t, body, strands };
        });
        // Places a tuft: at its anchor, stretched sideways so strands 85% of
        // its length reach just past the far edge (whichever edge its angle
        // points toward), then turned to its angle.
        const place = (g2d, t) => {
          const angle = (t.angle * Math.PI) / 180, dir = Math.cos(angle), reach = (dir > 0 ? 1.03 - t.x : t.x + 0.03) * W;
          g2d.setTransform(RES, 0, 0, RES, 0, 0);
          g2d.translate(t.x * W, horizon - t.above);
          g2d.scale(reach / (t.length * 0.85 * Math.abs(dir)), 1);
          g2d.rotate(angle);
        };
        const strokes = key => g2d => {
          for (const shape of shapes) {
            place(g2d, shape.t);
            for (const [pts, width, opacity] of shape[key]) {
              g2d.strokeStyle = `rgba(255, 255, 255, ${Math.min(1, opacity * shape.t.opacity * BOOST)})`;
              g2d.lineWidth = width;
              g2d.beginPath();
              pts.forEach(([x, y], i) => (i ? g2d.lineTo(x, y) : g2d.moveTo(x, y)));
              g2d.stroke();
            }
          }
        };
        const body = layer(w, h, 8, strokes('body')), fine = layer(w, h, 3, strokes('strands'));
        // Strands over bodies, then onto one white image whose alpha is the mask.
        const canvas = document.createElement('canvas'), g2d = canvas.getContext('2d');
        canvas.width = w;
        canvas.height = h;
        const img = g2d.createImageData(w, h), px = img.data;
        for (let i = 0; i < w * h; i++) {
          const a = body[i] / 255, b = fine[i] / 255;
          px[i * 4] = px[i * 4 + 1] = px[i * 4 + 2] = 255;
          px[i * 4 + 3] = Math.round((a + b - a * b) * 255);
        }
        g2d.putImageData(img, 0, 0);
        const mask = el('mask', { id: ctx.id('cirrus'), maskUnits: 'userSpaceOnUse', x: 0, y: 0, width: W, height: horizon }, ctx.defs);
        el('image', { href: canvas.toDataURL('image/png'), x: 0, y: 0, width: w / RES, height: h / RES, preserveAspectRatio: 'none' }, mask);
        rect = el('rect', { width: W, height: horizon, mask: `url(#${ctx.id('cirrus')})` }, ctx.layer);
      },
      render({ p }) {
        // Lit by the sky's own glow, warmest at dawn and dusk; at night a pale
        // blue-gray a little lighter than the dark sky, a touch fainter.
        const day = mix(mix(p.cloud[0], p.glow, p.glowA * 0.6), p.sky[1], 0.15);
        rect.setAttribute('fill', mix(day, '#9aa2c4', 0.4 * p.stars));
        rect.setAttribute('opacity', ((1 - 0.3 * p.stars) / BOOST).toFixed(3));
      },
    };
  };
})();
