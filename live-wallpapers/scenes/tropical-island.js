// A tropical beach, looking out to sea: pale sand in the foreground, a
// shoreline running down to the right, edged with faint foam and moving
// with the tide,
// shallows glowing turquoise over sand and dark reefs, deepening to blue at
// a level horizon, and the partly cloudy sky of Old Town above. A coconut
// palm leans in from the bottom left, its trunk curving up to a crown of
// long arching fronds that sway in the breeze, and by day it casts its
// shadow across the sand, swinging from right to left as the sun crosses
// from east (left) to west (right).
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, lerp, smooth, clamp01, rng, mix, fbm, along, needle, silhouette, lightSide } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors). sky, cloud, glow, glowA, stars: as Old
  // Town's sky. ocean: open sea [horizon, near] (see `water`); lagoon: the
  // shallows [turquoise, over the sand at the shore]; reef: coral under the
  // shallows; sand: [at the shore, underfoot]; wet: sand the waves just
  // left; palm: fronds [lit, shaded]; trunk: the palm's bark.
  const PALETTE = [
    { h: 0,    sky: ['#060a1a', '#0e1532', '#1e2448'], cloud: ['#1e2550', '#151b3e'], glow: '#3a3f7a', glowA: 0,    stars: 1,
      ocean: ['#101c3e', '#0a1430'], lagoon: ['#12304a', '#1c3a52'], reef: '#081424', sand: ['#3a3e56', '#34374e'], wet: '#262a40', palm: ['#0e161a', '#090e12'], trunk: '#141012' },
    { h: 4.5,  sky: ['#070b1c', '#111838', '#252c58'], cloud: ['#232b56', '#171d42'], glow: '#4a4a8a', glowA: 0.1,  stars: 1,
      ocean: ['#14203f', '#0b1532'], lagoon: ['#163450', '#203e56'], reef: '#0a1628', sand: ['#40445c', '#383b52'], wet: '#2a2e46', palm: ['#10181c', '#0a1014'], trunk: '#161214' },
    { h: 5.6,  sky: ['#1a2250', '#3e3e78', '#a27a9c'], cloud: ['#6a5f94', '#4a4478'], glow: '#e48aa0', glowA: 0.45, stars: 0.4,
      ocean: ['#5a5a8e', '#2a3262'], lagoon: ['#3a6a8a', '#6a86a0'], reef: '#1a2a48', sand: ['#8a7c94', '#7a6c86'], wet: '#5a5070', palm: ['#1e2a2e', '#141c20'], trunk: '#2a2226' },
    { h: 6.6,  sky: ['#3a4a8c', '#c47a9c', '#ffb487'], cloud: ['#ffc7b0', '#e28fa6'], glow: '#ffcf86', glowA: 0.95, stars: 0,
      ocean: ['#c890a4', '#3a5a8e'], lagoon: ['#5aa8b4', '#c4c8b8'], reef: '#2a4a6a', sand: ['#f2cca8', '#e2b898'], wet: '#b48c80', palm: ['#4a6a30', '#24381e'], trunk: '#5a4232' },
    { h: 8,    sky: ['#5d9bd6', '#a2c8e6', '#f3e6d4'], cloud: ['#ffffff', '#e2e8f0'], glow: '#fff0c8', glowA: 0.4,  stars: 0,
      ocean: ['#2a6ab8', '#2a90c8'], lagoon: ['#34c4c8', '#a8ecde'], reef: '#1d5a78', sand: ['#f6ead4', '#efdcbe'], wet: '#d8c4a4', palm: ['#6ab040', '#2e6428'], trunk: '#7a6048' },
    { h: 12,   sky: ['#4a8ed4', '#8cbde6', '#dde8ee'], cloud: ['#ffffff', '#dfe6ee'], glow: '#ffffff', glowA: 0.3,  stars: 0,
      ocean: ['#1e5cb4', '#2396d0'], lagoon: ['#2ccfd0', '#b0f0e4'], reef: '#18587a', sand: ['#faf0dc', '#f2e2c4'], wet: '#dccaa8', palm: ['#74bc44', '#2c6a26'], trunk: '#86684c' },
    { h: 16,   sky: ['#4f89cc', '#96bfe2', '#f0dcbc'], cloud: ['#fff6e8', '#ead8c8'], glow: '#ffe2a8', glowA: 0.45, stars: 0,
      ocean: ['#2a64b0', '#2a8cc0'], lagoon: ['#38c0c0', '#b8e8d4'], reef: '#1e5474', sand: ['#f8e6c8', '#eed6b0'], wet: '#d8bf98', palm: ['#6ca83e', '#2e5e24'], trunk: '#7a5a40' },
    { h: 18.6, sky: ['#4a4c94', '#e27c78', '#ffc27a'], cloud: ['#ffc0a0', '#e6809a'], glow: '#ffc070', glowA: 1,    stars: 0,
      ocean: ['#e0968a', '#3a4e84'], lagoon: ['#5a90a8', '#d8b8a0'], reef: '#2a3a60', sand: ['#f4c09a', '#e0a88a'], wet: '#b8847a', palm: ['#3a4a28', '#1e2a1a'], trunk: '#4a3028' },
    { h: 19.6, sky: ['#1d2357', '#6c4987', '#e2828a'], cloud: ['#b0708e', '#6a4a7c'], glow: '#f08a80', glowA: 0.55, stars: 0.3,
      ocean: ['#7a5a8e', '#242a5a'], lagoon: ['#3a5a80', '#7a6a88'], reef: '#1a2446', sand: ['#8a7086', '#76607a'], wet: '#5a4a68', palm: ['#182022', '#10161a'], trunk: '#221a1e' },
    { h: 20.6, sky: ['#0c1132', '#22295b', '#463b72'], cloud: ['#2e3262', '#1e2350'], glow: '#6a5a9a', glowA: 0.12, stars: 0.85,
      ocean: ['#2a3262', '#121a3e'], lagoon: ['#1a3452', '#2a3a58'], reef: '#0c162e', sand: ['#48465e', '#3e3d54'], wet: '#2e2e46', palm: ['#0e1618', '#0a1014'], trunk: '#161214' },
    { h: 22,   sky: ['#060a1a', '#0e1532', '#1e2448'], cloud: ['#1e2550', '#151b3e'], glow: '#3a3f7a', glowA: 0,    stars: 1,
      ocean: ['#101c3e', '#0a1430'], lagoon: ['#12304a', '#1c3a52'], reef: '#081424', sand: ['#3a3e56', '#34374e'], wet: '#262a40', palm: ['#0e161a', '#090e12'], trunk: '#141012' },
  ];

  const f1 = v => v.toFixed(1);
  const TAU = Math.PI * 2;

  // The shoreline: where the sea meets the sand at x, running gently down
  // to the right from about three fifths of the way from the horizon to the
  // bottom at the left edge, close in front of the palm, and sagging a
  // little in the middle like a bay.
  // A shoreline that bulges up instead makes the sand below read as a mound.
  // The tide (-1 low to 1 high, see `tideAt`) moves it TIDE of the way from
  // the horizon to the bottom either way: up the beach at high water, down
  // toward the sea at low.
  const TIDE = 0.05;
  const shoreY = (x, { W, H, horizon }, tide = 0) => {
    const u = x / W;
    return horizon + (H - horizon) * (0.6 + 0.1 * u + 0.025 * Math.sin(Math.PI * u) + TIDE * tide);
  };
  // The sand as a polygon, from the shoreline down past the bottom.
  const sandPolygon = (layout, tide) => {
    const { W, H } = layout, pts = [];
    for (let x = -10; x <= W + 10; x += 10) pts.push([x, shoreY(x, layout, tide)]);
    return [...pts, [W + 10, H + 10], [-10, H + 10]];
  };
  // The tide at hour h, from -1 (low) to 1 (high): two high waters a day,
  // when the moon is highest and again twelve hours later, with the low
  // waters between. A real tide runs on the moon's day of about 24 h 50 m;
  // twelve-hour cycles keep this one the same every day, so the scene
  // loops at midnight without a jump.
  const tideAt = (h, moon) => Math.cos((TAU * (h - moon.transit)) / 12);

  // ---- Shallows ----
  // Over the open sea (see `water`): turquoise shallows fading in toward
  // the shore and paling over the sand near it, dark reefs showing through
  // them.
  function shallows() {
    let stops, reefs;
    return {
      build(ctx) {
        const { layout } = ctx, { W, horizon } = layout, bottom = shoreY(W, layout);
        const grad = el('linearGradient', { id: ctx.id('lagoon'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: f1(horizon), x2: 0, y2: f1(bottom) }, ctx.defs);
        stops = [[0.12, 0], [0.4, 0.7], [0.75, 0.9], [1, 1]].map(([offset, o]) => el('stop', { offset, 'stop-opacity': o }, grad));
        el('rect', { y: f1(horizon), width: W, height: f1(bottom - horizon + 20), fill: `url(#${ctx.id('lagoon')})` }, ctx.layer);
        // Reefs: lumpy patches flattened by the low view, in the band where
        // the shallows begin, more of them toward the right.
        const r = rng(4101), pieces = [], lump = fbm(4103, 2);
        for (let i = 0, count = Math.max(3, Math.round(W / 120)); i < count; i++) {
          const x = W * (0.2 + 0.85 * r() ** 0.7), top = horizon + (shoreY(x, layout) - horizon) * lerp(0.45, 0.85, r());
          const rx = lerp(20, 70, r()) * (0.6 + (top - horizon) / 300), ry = rx * lerp(0.08, 0.16, r());
          pieces.push(Array.from({ length: 18 }, (_, k) => {
            const a = (k / 18) * TAU, wob = 0.65 + 0.7 * lump(i * 7 + k / 3);
            return [x + Math.cos(a) * rx * wob, top + Math.sin(a) * ry * wob];
          }));
        }
        reefs = el('path', { d: silhouette(pieces) }, ctx.layer);
      },
      render({ p, h, moon }) {
        stops.forEach((s, i) => s.setAttribute('stop-color', i < 2 ? p.lagoon[0] : mix(p.lagoon[0], p.lagoon[1], (i - 1) / 2)));
        // The reefs show through the shallows more as the tide goes out.
        const tide = tideAt(h, moon);
        setAttrs(reefs, { fill: p.reef, opacity: (0.45 - 0.15 * tide).toFixed(3) });
      },
    };
  }

  // ---- Beach ----
  // The sand, shaded from the shore to underfoot, with a band of wet sand
  // above the water that follows the tide: widest at high tide, when deeper
  // water over the reef lets bigger waves run up the beach; trailing the
  // water a little as it falls, while the sand drains (see DRY_H); narrow
  // at low tide, with the waves spent on the reef. Then a wrack line of seaweed and flotsam along that mark; a faint line of foam
  // where the water meets the sand; and odd bits of driftwood, twigs and
  // shells scattered about. The foam moves only with the tide: the scene
  // redraws once a minute, so waves washing in and out would jump.
  // Hours wet sand takes to drain once the tide leaves it: short enough
  // that the shrinking run-up outpaces it, so the band stays widest around
  // high tide and narrows as the water falls.
  const DRY_H = 0.4;
  function beach() {
    let layout, sandStops, sand, wet, wrack, foam, debris;
    // How far up the sand the waves wet it at a given tide: past the
    // waterline by their run-up, which grows with the tide and reaches
    // farther on the right where the beach is flatter. At high tide it is
    // the high-water mark. It only climbs as the tide does, so the highest
    // tide of a stretch also wets the most sand.
    const wetTo = (x, tide) => shoreY(x, layout, tide) + (layout.H - layout.horizon) * lerp(0.018, 0.05, x / layout.W) * lerp(0.25, 1.4, (tide + 1) / 2);
    const highWater = x => wetTo(x, 1);
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, horizon } = layout;
        const grad = el('linearGradient', { id: ctx.id('sand'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: f1(shoreY(0, layout)), x2: 0, y2: H }, ctx.defs);
        sandStops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 1 }, grad)];
        sand = el('path', { fill: `url(#${ctx.id('sand')})` }, ctx.layer);
        wet = el('path', {}, ctx.layer);
        // The wrack line: dark bits strewn along the high-water mark.
        const wr = rng(4231), strewn = [];
        for (let x = -10; x < W + 10; x += 3 + wr() * 9) {
          const y = highWater(x) + (wr() - 0.5) * 4, len = lerp(2, 7, wr()), a = (wr() - 0.5) * 0.5;
          strewn.push([[x, y], [x + Math.cos(a) * len, y + Math.sin(a) * len - 0.5], [x + Math.cos(a) * len, y + Math.sin(a) * len + 0.9]]);
        }
        wrack = el('path', { d: silhouette(strewn) }, ctx.layer);
        foam = el('path', {}, ctx.layer);
        // Debris: little dark slivers and specks, thicker and larger toward
        // the viewer, and a couple of bleached sticks.
        const r = rng(4201), bits = [];
        for (let i = 0, count = Math.round(W / 25); i < count; i++) {
          const x = r() * W, y0 = highWater(x) + 14, y = lerp(y0, H, r() ** 0.6), near = (y - y0) / (H - y0 + 1);
          const len = lerp(2, 16, near) * lerp(0.4, 1.2, r()), a = (r() - 0.5) * 0.6;
          bits.push([[x, y], [x + Math.cos(a) * len, y + Math.sin(a) * len - 0.6], [x + Math.cos(a) * len, y + Math.sin(a) * len + 0.6 + near]]);
        }
        debris = el('path', { d: silhouette(bits) }, ctx.layer);
      },
      render({ p, h, moon }) {
        const { W } = layout, tide = tideAt(h, moon);
        sandStops[0].setAttribute('stop-color', p.sand[0]);
        sandStops[1].setAttribute('stop-color', p.sand[1]);
        sand.setAttribute('d', silhouette([sandPolygon(layout, tide)]));
        // Wet sand from the water's edge up to where the highest tide of the
        // last DRY_H hours wetted it.
        let wetTide = tide;
        for (let k = 1; k <= 4; k++) wetTide = Math.max(wetTide, tideAt(h - (DRY_H * k) / 4, moon));
        const waterline = [], mark = [];
        for (let x = -10; x <= W + 10; x += 10) {
          waterline.push([x, shoreY(x, layout, tide)]);
          mark.push([x, wetTo(x, wetTide)]);
        }
        setAttrs(wet, { d: silhouette([[...waterline, ...mark.reverse()]]), fill: p.wet, opacity: 0.55 });
        setAttrs(wrack, { fill: mix(p.wet, p.trunk, 0.7), opacity: 0.55 });
        setAttrs(debris, { fill: mix(p.sand[1], p.trunk, 0.6), opacity: 0.5 });
        // Foam: a thin, faint line along the water's edge.
        const edge = [];
        for (let x = -10; x <= W + 10; x += 10) edge.push([x, shoreY(x, layout, tide)]);
        const band = [...edge.map(([x, y]) => [x, y - 0.6]), ...edge.slice().reverse().map(([x, y]) => [x, y + 1.4])];
        setAttrs(foam, { d: silhouette([band]), fill: mix(p.lagoon[1], '#ffffff', 0.7), opacity: 0.35 });
      },
    };
  }

  // ---- The palm ----
  // A coconut palm leaning in from the bottom left: a trunk that flares at
  // its roots, curves up and to the right and straightens toward the top,
  // ringed with old leaf scars; a cluster of coconuts at the crown; and
  // long fronds (FRONDS) arching out all round and drooping at their tips,
  // each a curved midrib with drooping leaflets down both sides. The ones
  // behind the crown are drawn first and darker. Built around its base at
  // (0, 0), scaled to the view; the fronds sway a few degrees in the breeze,
  // each on its own rhythm. By day the palm casts its shadow on the sand:
  // the same shapes drawn again, flattened onto the ground by a skew that
  // follows the sun (see `shadowMatrix`) and clipped to the beach.
  //
  // Fronds: [angle from straight up, clockwise, in degrees; length as a
  // share of the trunk's height; behind the crown].
  const FRONDS = [
    [-150, 0.46, true], [-118, 0.52, false], [-84, 0.55, false], [-52, 0.52, true], [-28, 0.5, false],
    [-6, 0.46, true], [14, 0.5, false], [38, 0.53, true], [62, 0.56, false], [92, 0.55, false],
    [122, 0.5, true], [150, 0.47, false], [176, 0.42, false], [-172, 0.4, true],
  ];
  // The trunk's height in units at full size, and the palm's size against it.
  const TRUNK_H = 600, PALM_SCALE = 0.36;

  // One frond from the crown at (x, y), leaving along angle `a0` (radians)
  // for `len` units: a midrib that droops toward the ground, more the more
  // level it starts, and leaflets on both sides. Returns [leaflets on the
  // upper side, leaflets on the lower side, midrib] as polygon lists.
  function frond(x, y, a0, len, r) {
    const toward = Math.sign(a0 || 1), level = Math.abs(Math.sin(a0));
    const droop = toward * (0.35 + 0.9 * level ** 0.6 + r() * 0.3), steps = 26;
    const upper = [], lower = [], rib = [];
    let [px, py] = [x, y];
    for (let i = 0; i <= steps; i++) {
      const u = i / steps, a = a0 + droop * u ** 1.4;
      rib.push([px, py, a]);
      if (i > 1) {
        const lf = len * (0.05 + 0.25 * Math.sin(Math.PI * Math.min(1, u * 1.05)) ** 0.7) * (0.85 + r() * 0.3);
        for (const side of [-1, 1]) {
          // Leaflets angle forward along the midrib, then hang toward the
          // ground under their own weight.
          let la = a + side * (0.95 + r() * 0.35);
          const down = Math.PI * Math.sign(la || 1) - la;
          la += down * 0.3;
          const leaf = needle(px, py, la, lf, lf * 0.06, side * (0.15 + r() * 0.25) + down * 0.25);
          (Math.cos(la) > -0.1 ? upper : lower).push(leaf);
        }
      }
      [px, py] = along(px, py, a, len / steps);
    }
    const w = len * 0.007;
    const midrib = [...rib.map(([rx, ry, a], i) => [rx - Math.cos(a) * w * (1 - i / steps * 0.8), ry - Math.sin(a) * w * (1 - i / steps * 0.8)]),
                    ...rib.slice().reverse().map(([rx, ry, a], i) => [rx + Math.cos(a) * w * (0.2 + i / steps * 0.8), ry + Math.sin(a) * w * (0.2 + i / steps * 0.8)])];
    return [upper, lower, [midrib]];
  }

  function palm() {
    let layout, base, crown, parts, sways, shadowGroup, clipShape;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, n } = layout, k = lerp(0.62, 1, n) * PALM_SCALE;
        base = [W * lerp(0.2, 0.17, n), H * 0.93];
        // How far the crown leans right of the base: less in a narrow strip,
        // so the crown stays in view.
        const lean = Math.min(270 * k, W * 0.42), h = TRUNK_H * k;
        const P = [[0, 0], [lean * 0.55, -110 * k], [lean * 0.85, -h + 230 * k], [lean, -h]];
        const bez = u => {
          const v = 1 - u;
          return [0, 1].map(c => v * v * v * P[0][c] + 3 * v * v * u * P[1][c] + 3 * v * u * u * P[2][c] + u * u * u * P[3][c]);
        };
        crown = P[3];
        const r = rng(4301);

        // Trunk: tapering along the curve, flared at the foot. Its width is
        // laid across the curve, except near the foot, where it turns level
        // so the leaning trunk stands squarely on the sand instead of ending
        // in a slanted cut.
        const axis = Array.from({ length: 41 }, (_, i) => {
          const u = i / 40, [x, y] = bez(u), [x2, y2] = bez(Math.min(1, u + 0.01)), [x1, y1] = bez(Math.max(0, u - 0.01));
          const l = Math.hypot(x2 - x1, y2 - y1) || 1, half = (lerp(17, 8, u ** 0.8) * (1 + 0.9 * Math.exp(-u * 14))) * k;
          const across = smooth(clamp01(u / 0.12));
          return [x, y, lerp(half, (-(y2 - y1) / l) * half, across), lerp(0, ((x2 - x1) / l) * half, across)];
        });
        const trunk = [...axis.map(([x, y, nx, ny]) => [x + nx, y + ny]), ...axis.slice().reverse().map(([x, y, nx, ny]) => [x - nx, y - ny])];
        // Leaf scars: thin dark rings across the trunk, closer together near the top.
        const rings = [];
        for (let u = 0.04; u < 0.97; u += lerp(0.035, 0.015, u) * (0.7 + r() * 0.6)) {
          const i = Math.round(u * 40), [x, y, nx, ny] = axis[i], t = 1.2 * k;
          rings.push([[x - nx, y - ny], [x + nx, y + ny], [x + nx, y + ny + t], [x - nx, y - ny + t]]);
        }
        // The foot: a low mound of sand heaped round the trunk, and a tangle
        // of thin roots spilling out of the base over it, splaying sideways
        // and down onto the sand.
        const foot = axis[0][2] * 1.6;
        const mound = [...Array.from({ length: 13 }, (_, q) => {
          const a = (q / 12) * Math.PI;
          return [Math.cos(a) * foot * 1.9, -Math.sin(a) * 6 * k];
        }), [-foot * 1.9, 2 * k], [foot * 1.9, 2 * k]];
        const roots = Array.from({ length: 22 }, () => {
          const side = r() < 0.5 ? -1 : 1, x = side * foot * lerp(0.2, 0.9, r()), y = -lerp(0, 10, r()) * k;
          const a = side * lerp(1.7, 2.6, r()), len = lerp(8, 24, r()) * k;
          return needle(x, y, a, len, lerp(0.5, 1.2, r()) * k, side * (r() - 0.3) * 0.6);
        });
        const [cx, cy] = crown;
        const nuts = Array.from({ length: 6 }, (_, i) => {
          const a = (i / 6) * TAU + r(), d = lerp(6, 16, r()) * k, rad = lerp(9, 12, r()) * k;
          return Array.from({ length: 12 }, (_, q) => [cx + Math.cos(a) * d + Math.cos((q / 12) * TAU) * rad, cy + 10 * k + Math.sin(a) * d * 0.6 + Math.sin((q / 12) * TAU) * rad]);
        });
        // Frond bases: dark fibrous stubs around the top of the trunk.
        const stubs = Array.from({ length: 10 }, (_, i) => {
          const a = (i / 10) * TAU, len = lerp(14, 26, r()) * k;
          return [[cx - 4 * k, cy], [cx + 4 * k, cy], along(cx, cy, a, len)];
        });

        // Parts, in paint order: [role, polygons, frond index or -1]. Roles
        // name the palette color each takes (see `render`).
        parts = [['mound', [mound], -1], ['root', roots, -1], ['trunk', [trunk], -1], ['ring', rings, -1], ['stub', stubs, -1]];
        const fronds = FRONDS.map(([deg, share, back], i) => {
          const [up, low, rib] = frond(cx, cy, (deg * Math.PI) / 180 + (r() - 0.5) * 0.1, share * h, rng(4400 + i * 17));
          return { back, pieces: [[back ? 'back' : 'lit', up, i], [back ? 'back' : 'shade', low, i], ['rib', rib, i]] };
        });
        fronds.filter(f => f.back).forEach(f => parts.push(...f.pieces));
        parts.push(['nut', nuts, -1]);
        fronds.filter(f => !f.back).forEach(f => parts.push(...f.pieces));

        // Two copies: the shadow on the sand, then the palm itself. Each
        // frond sits in its own group in both, turned together as it sways.
        const clip = el('clipPath', { id: ctx.id('sand') }, ctx.defs);
        clipShape = el('path', {}, clip);
        const shadowOuter = el('g', { 'clip-path': `url(#${ctx.id('sand')})` }, ctx.layer);
        shadowGroup = el('g', {}, shadowOuter);
        const place = `translate(${f1(base[0])} ${f1(base[1])})`;
        const shadowInner = el('g', { transform: place }, shadowGroup), tree = el('g', { transform: place }, ctx.layer);
        sways = FRONDS.map(() => []);
        const groupFor = (parent, i, cache) => {
          if (i < 0) return parent;
          if (!cache[i]) { cache[i] = el('g', {}, parent); sways[i].push(cache[i]); }
          return cache[i];
        };
        const shadowCache = {}, treeCache = {};
        parts = parts.map(([role, polys, i]) => {
          const d = silhouette(polys);
          el('path', { d }, groupFor(shadowInner, i, shadowCache));
          return [role, el('path', { d }, groupFor(tree, i, treeCache))];
        });
      },
      render({ p, h, minutes, sun, moon }) {
        // The shadow falls only on the sand, wherever the tide leaves it.
        clipShape.setAttribute('d', silhouette([sandPolygon(layout, tideAt(h, moon))]));
        // The midribs' pale straw tint only shows in daylight; at night they
        // go dark with the rest of the palm.
        const colors = {
          mound: mix(p.sand[1], p.trunk, 0.18), root: mix(p.trunk, '#000000', 0.15), trunk: p.trunk, ring: mix(p.trunk, '#000000', 0.35), stub: mix(p.trunk, '#000000', 0.25), nut: mix(p.trunk, p.palm[1], 0.45),
          lit: p.palm[0], shade: p.palm[1], back: mix(p.palm[1], '#000000', 0.2), rib: mix(p.palm[0], '#e8dc98', 0.35 * (1 - p.stars)),
        };
        for (const [role, path] of parts) path.setAttribute('fill', colors[role]);
        // Each frond sways on its own slow rhythm, more when the breeze
        // picks up in the afternoon.
        const breeze = 1.5 + 1.5 * Math.sin(((minutes / 60 - 9) / 24) * TAU) ** 2;
        sways.forEach((groups, i) => {
          const a = breeze * (Math.sin(TAU * (minutes / (4 + (i % 3)) + i * 0.37)) + 0.4 * Math.sin(TAU * (minutes / 1.7 + i * 0.61)));
          const [cx, cy] = crown;
          groups.forEach(g => g.setAttribute('transform', `rotate(${a.toFixed(2)} ${f1(cx)} ${f1(cy)})`));
        });
        // The shadow: the palm flattened onto the sand away from the sun,
        // long when the sun is low, short at noon; the moon casts a faint one.
        // It falls sideways and a little up the beach, toward the sea, so
        // the crown's shadow lands on the sand in view: the palm stands near
        // the bottom edge, and a shadow falling toward the viewer would put
        // everything but the trunk's below the screen.
        const side = lightSide({ sun, moon }, layout.W);
        const byMoon = !sun.up && moon.up;
        const strength = sun.up ? sun.edge * (1 - p.stars) * 0.3 : moon.up ? moon.edge * p.stars * 0.12 : 0;
        if (strength < 0.005) { shadowGroup.setAttribute('visibility', 'hidden'); return; }
        const alt = sun.up ? sun.alt : Math.sin(Math.PI * clamp01(moon.t));
        const sx = -side * 1.3, sy = -(0.06 + 0.12 * (1 - alt));
        const [bx, by] = base;
        // x' = x + sx·(by − y), y' = by + sy·(by − y): each point drops to
        // the ground and slides away from the light by its height.
        setAttrs(shadowGroup, {
          visibility: 'visible', fill: byMoon ? '#0a0e20' : mix(p.sand[1], '#3a4a80', 0.6), opacity: strength.toFixed(3),
          transform: `matrix(1 0 ${f1(-sx)} ${(-sy).toFixed(3)} ${f1(sx * by)} ${f1(by * (1 + sy))})`,
        });
      },
    };
  }

  WP.registerScene('tropical-island', {
    title: 'Tropical Island',
    // In the tropics the pole sits low, so stars rise steeply; an island's
    // sea air leaves the night sky fairly clear.
    sky: { latitude: 17, clarity: 0.7 },
    palette: PALETTE,
    layout: ({ n }) => ({
      horizon: lerp(640, 610, n),   // a little below the middle, as from a standing eye on the beach
      s: lerp(0.5, 1, n),           // clouds: smaller where a full one wouldn't fit
    }),
    components: () => [
      C.sky(),
      C.stars(),
      C.milkyWay({ start: [0.2, 10], end: [0.55, -0.1] }),
      C.horizonGlow(),
      C.edgeCirrus(),
      C.meteors({ times: [21.7, 23.4, 1.3, 3.1, 4.4] }),
      C.contrails({ times: [9.1, 13.6, 16.8] }),
      ...C.partlyCloudy(),
      C.water(),
      shallows(),
      beach(),
      palm(),
    ],
  });
})();
