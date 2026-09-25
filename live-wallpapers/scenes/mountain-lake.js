// Mountain lake seen from a little above: steep forested slopes close in from
// both sides, and at the far end of the water the land recedes as layer after
// layer of hazy forest. The viewer stands on dark ground between two giant
// spruces and looks out through the gap, past big spruces on the bank below.
// East (sunrise) is on the left, west (sunset) on the right.
//
// Slopes are anchored at their lakeside tips and run off their own edge, so a
// narrow strip trims them instead of squeezing them; there they nearly meet,
// leaving a narrow reach of water down the middle. The sun and moon are never
// drawn, and clouds stay low, so UI can sit over the sky.
(() => {
  const WP = window.Wallpaper;
  const { el, lerp, fbm, rng, mix } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors); same fields as California's, in cooler
  // alpine greens and teals by day.
  const PALETTE = [
    { h: 0,    sky: ['#040a16', '#0b1630', '#172646'], haze: '#233257', mid: '#111b36', land: '#040810', ocean: ['#1a2748', '#040913'], cloud: ['#1c2649', '#131b3a'], glow: '#3a3f7a', glowA: 0,    stars: 1   },
    { h: 4.5,  sky: ['#050b1a', '#0f1a36', '#1f2d52'], haze: '#29385e', mid: '#141f3c', land: '#050912', ocean: ['#1f2c4e', '#050a16'], cloud: ['#222c52', '#161e40'], glow: '#4a4a8a', glowA: 0.1,  stars: 1   },
    { h: 5.6,  sky: ['#161f4a', '#383e74', '#8e7aa6'], haze: '#62618f', mid: '#2f3560', land: '#0c1022', ocean: ['#56598a', '#10142e'], cloud: ['#655f92', '#474576'], glow: '#dc90a8', glowA: 0.45, stars: 0.4 },
    { h: 6.6,  sky: ['#34508e', '#b58aa8', '#ffc49a'], haze: '#b39cbc', mid: '#5a6190', land: '#16203a', ocean: ['#c9a3b0', '#1f2c4c'], cloud: ['#ffd0b8', '#e09aac'], glow: '#ffd08e', glowA: 0.9,  stars: 0   },
    { h: 8,    sky: ['#4f94d4', '#98c6e6', '#e6eedf'], haze: '#a9c6cf', mid: '#5f8c8a', land: '#1d3a34', ocean: ['#7fb7c4', '#1d4a52'], cloud: ['#ffffff', '#e6eef4'], glow: '#fff0c8', glowA: 0.35, stars: 0   },
    { h: 12,   sky: ['#3a88d4', '#79b7e8', '#cfe7f2'], haze: '#9cc3cf', mid: '#4f8480', land: '#183630', ocean: ['#5aa8bc', '#0f4450'], cloud: ['#ffffff', '#e2edf6'], glow: '#ffffff', glowA: 0.25, stars: 0   },
    { h: 16,   sky: ['#4786cc', '#8fbde2', '#eadcbc'], haze: '#b3c0c4', mid: '#667f7e', land: '#223532', ocean: ['#72a9b8', '#1a4450'], cloud: ['#fff5e6', '#eedcca'], glow: '#ffe2a8', glowA: 0.45, stars: 0   },
    { h: 18.6, sky: ['#434e92', '#d7807e', '#ffc684'], haze: '#c294a4', mid: '#6d5f86', land: '#1f1d34', ocean: ['#dc9c90', '#262c50'], cloud: ['#ffc4a4', '#e2849c'], glow: '#ffbe72', glowA: 1,    stars: 0   },
    { h: 19.6, sky: ['#1b2356', '#634c88', '#d88690'], haze: '#735e8e', mid: '#3b3a5e', land: '#101224', ocean: ['#7c6292', '#151836'], cloud: ['#a8728f', '#644c7c'], glow: '#ec8c84', glowA: 0.55, stars: 0.3 },
    { h: 20.6, sky: ['#0b1231', '#20295a', '#413d72'], haze: '#343a68', mid: '#1d2547', land: '#080b18', ocean: ['#2a3462', '#0a0f24'], cloud: ['#2c3262', '#1c2350'], glow: '#6a5a9a', glowA: 0.12, stars: 0.85 },
    { h: 22,   sky: ['#040a16', '#0b1630', '#172646'], haze: '#233257', mid: '#111b36', land: '#040810', ocean: ['#1a2748', '#040913'], cloud: ['#1c2649', '#131b3a'], glow: '#3a3f7a', glowA: 0,    stars: 1   },
  ];

  // Layers far to near (see `ridges` for the fields). Far forest ridges span
  // the whole width. Slopes set `side` and a `tip` as [narrow, wide] fractions
  // of the width, measured from their own edge. Scene-only field: `pines`,
  // with tree height and average spacing in units, and `clearings`, how much
  // of the ridge stays bare (0 = unbroken forest).
  const LAYERS = [
    // Far end of the lake: forest ridges fading into the haze.
    { depth: 0.95, water: 0,   h: 150, len: 4000, pk: 0.5, r0: 1, shelf: 1, seed: 201, rough: 0.5,  wavelength: 260,
      pines: { size: 6, gap: 3, clearings: 0.3 }, reflect: 0.25, foam: false },
    { depth: 0.86, water: 0,   h: 105, len: 4000, pk: 0.5, r0: 1, shelf: 1, seed: 211, rough: 0.5,  wavelength: 200,
      pines: { size: 7, gap: 3.5, clearings: 0.3 }, reflect: 0.25, foam: false },
    { depth: 0.76, water: 1,   h: 70,  len: 4000, pk: 0.5, r0: 1, shelf: 1, seed: 223, rough: 0.45, wavelength: 160,
      pines: { size: 8, gap: 4, clearings: 0.3 }, reflect: 0.3, foam: false },
    // Valley walls, far pair then near pair, each dropping steeply to the water.
    { side: 'left',  depth: 0.62, water: 8,   h: 260, len: 340, tip: [0.42, 0.30], pk: 0.1, r0: 1, shelf: 0.12, seed: 233, rough: 0.5,
      ridged: true, wavelength: 120, pines: { size: 10, gap: 5, clearings: 0.45 }, reflect: 0.3 },
    { side: 'right', depth: 0.6,  water: 12,  h: 280, len: 360, tip: [0.42, 0.28], pk: 0.1, r0: 1, shelf: 0.12, seed: 241, rough: 0.5,
      ridged: true, wavelength: 130, pines: { size: 10, gap: 5, clearings: 0.45 }, reflect: 0.3 },
    { side: 'left',  depth: 0.38, water: 90,  h: 200, len: 260, tip: [0.50, 0.22], pk: 0.1, r0: 1, shelf: 0.15, seed: 251, rough: 0.45,
      ridged: true, wavelength: 100, pines: { size: 14, gap: 6, clearings: 0.4 }, reflect: 0.35 },
    { side: 'right', depth: 0.34, water: 150, h: 190, len: 240, tip: [0.45, 0.20], pk: 0.1, r0: 1, shelf: 0.15, seed: 263, rough: 0.45,
      ridged: true, wavelength: 110, pines: { size: 16, gap: 7, clearings: 0.4 }, reflect: 0.35 },
  ];

  // The viewer's bank: a rise in the bottom-left corner holding a few big
  // spruces up close, the way the cypresses stand on the California cliff.
  const bank = ({ H, n, horizon }) => {
    const size = lerp(75, 150, n);
    return {
      side: 'left', depth: 0, water: H - horizon, h: lerp(110, 190, n), len: 900, tip: [0.8, 0.4], pk: 0.35, r0: 0.9, shelf: 0.35,
      seed: 271, rough: 0.3, bushes: 1, pines: { size, gap: size * 0.4, clearings: 0, detailed: true, leans: { 1: -8 } }, foam: false, rim: 0.35,
    };
  };

  const f1 = v => v.toFixed(1);
  const subpath = pts => 'M' + pts.map(([x, y]) => `${f1(x)} ${f1(y)}`).join('L') + 'Z';

  // Conifer silhouette with its own random build: tier count, overall width,
  // how far each branch tier reaches and droops, and slightly different left
  // and right sides. One closed subpath wound the same way every time (up the
  // left side, down the right), so trees sharing a path merge where they
  // overlap instead of cutting holes. `jitter` is how much tier reach varies.
  function conifer(x, base, h, rand, { tiers = 3 + Math.floor(rand() * 5), width = 0.32 + rand() * 0.22, jitter = 0.4 } = {}) {
    const trunkH = h * (0.05 + rand() * 0.05), trunkW = h * 0.022, crown = h - trunkH;
    const side = dir => {
      const pts = [[x + dir * trunkW, base], [x + dir * trunkW, base - trunkH]];
      for (let k = 0; k < tiers; k++) {
        const t = k / tiers;
        const reach = (width * h / 2) * (1 - t) ** 0.85 * (1 - jitter / 2 + rand() * jitter);
        const droop = (crown / tiers) * (0.1 + rand() * 0.25);
        pts.push([x + dir * reach, base - trunkH - t * crown + droop]);
        pts.push([x + dir * reach * (0.3 + rand() * 0.2), base - trunkH - (t + 0.75 / tiers) * crown]);
      }
      return pts;
    };
    return subpath([...side(-1), [x + (rand() - 0.5) * h * 0.02, base - h], ...side(1).reverse()]);
  }

  // Winds a polygon clockwise on screen, so every piece of a merged silhouette
  // adds to the fill under the nonzero rule instead of cutting a hole where it
  // overlaps another.
  function clockwise(pts) {
    let area = 0;
    pts.forEach(([x1, y1], i) => { const [x2, y2] = pts[(i + 1) % pts.length]; area += x1 * y2 - x2 * y1; });
    return area >= 0 ? pts : pts.slice().reverse();
  }

  // One spruce bough: a limb arching out from the trunk and drooping at the
  // tip (lower boughs sag, upper ones sweep up), carrying foliage that thins
  // toward the tip, with small tufts along the top and a ragged underside of
  // hanging needle clumps. `rel` is the bough's length as a share of the tree
  // height; the number of clumps follows it rather than the absolute length,
  // so a tree keeps its exact shape at any size.
  function bough(x0, y0, len, rel, dir, t, rand) {
    const steps = Math.max(5, Math.round(rel * 110));
    const droop = len * lerp(0.35, 0.05, t) * (0.7 + rand() * 0.6);
    const rise = len * lerp(0.05, 0.25, t);
    const mass = len * (0.14 + rand() * 0.08);
    const upper = [], lower = [];
    for (let i = 0; i <= steps; i++) {
      const u = i / steps;
      const x = x0 + dir * len * u;
      const y = y0 - rise * Math.sin(Math.PI * u * 0.7) + droop * u * u;
      const th = mass * (1 - u) ** 0.5 + len * 0.02;
      upper.push([x, y - (i % 2 ? rand() * th * 0.25 : 0)]);
      lower.push([x + dir * (rand() - 0.5) * (len / steps) * 0.6, y + th * (i % 2 ? 1 + rand() * 0.5 : 0.55)]);
    }
    return [...upper, ...lower.reverse()];
  }

  // Foliage on a bough growing toward the viewer: seen end-on it is a short,
  // drooping tuft spanning x ± w over the trunk, with a ragged underside.
  function frontTuft(x, y, w, rand) {
    const steps = 6, upper = [], lower = [];
    for (let i = 0; i <= steps; i++) {
      const u = i / steps, px = x - w + 2 * w * u, arch = Math.sin(Math.PI * u);
      upper.push([px, y - w * 0.18 * arch + w * 0.2 * (1 - arch)]);
      lower.push([px, y + w * (0.25 + 0.2 * arch) * (i % 2 ? 1.2 + rand() * 0.4 : 0.8)]);
    }
    return [...upper, ...lower.reverse()];
  }

  // Spruce built from its parts, for trees close enough to show them: a
  // tapering trunk with a flared base, boughs on both sides at irregular
  // heights, shorter toward the top, and the odd one missing so the tree reads
  // as open branches rather than a solid cone. Boughs root inside the trunk so
  // none floats free of it, and tufts on boughs growing toward the viewer hide
  // the trunk here and there. `reach` is the longest bough as a share of the
  // height; `bare` the share of trunk below the lowest boughs, which carries a
  // few dead branch stubs; `lean` tilts the whole tree about its base, in
  // degrees, positive to the right.
  function spruce(x, base, size, rand, { reach = 0.24, bare = 0.06 + rand() * 0.06, lean = 0 } = {}) {
    const tw = size * 0.018, bareH = size * bare;
    const pieces = [[[x - tw * 1.8, base], [x - tw, base - size * 0.04], [x - tw * 0.35, base - size * 0.6], [x, base - size],
                     [x + tw * 0.35, base - size * 0.6], [x + tw, base - size * 0.04], [x + tw * 1.8, base]]];
    for (let k = 0, stubs = Math.round(bare * 14); k < stubs; k++) {
      const dir = rand() < 0.5 ? -1 : 1, y = base - bareH * (0.25 + rand() * 0.7), len = size * (0.025 + rand() * 0.035);
      pieces.push([[x + dir * tw * 0.7, y - size * 0.006], [x + dir * (tw + len), y + len * (0.3 + rand() * 0.4)], [x + dir * tw * 0.7, y + size * 0.006]]);
    }
    const count = Math.round(14 + rand() * 8);
    for (let k = 0; k < count; k++) {
      for (const dir of [-1, 1]) {
        if (rand() < 0.12) continue;
        const t = (k + rand() * 0.8) / count;      // 0 = lowest bough, 1 = the top
        const rel = reach * (1 - t) ** 0.9 * (0.65 + rand() * 0.5) + 0.015;
        pieces.push(bough(x - dir * tw * 0.3, base - bareH - t * (size - bareH) * 0.97, size * rel, rel, dir, t, rand));
      }
      if (rand() < 0.35) {
        const t = (k + rand()) / count;
        pieces.push(frontTuft(x + (rand() - 0.5) * tw, base - bareH - t * (size - bareH) * 0.97, size * (reach * (1 - t) * 0.3 + 0.02), rand));
      }
    }
    const a = (lean * Math.PI) / 180, cos = Math.cos(a), sin = Math.sin(a);
    const tilt = ([px, py]) => [x + (px - x) * cos - (py - base) * sin, base + (px - x) * sin + (py - base) * cos];
    return pieces.map(p => subpath(clockwise(lean ? p.map(tilt) : p))).join('');
  }

  // Trees along a ridge, placed from its tip inland so they stay attached to
  // the same spots on the ridge as a resize trims it, and thinned into stands
  // and clearings by slow noise. Each tree draws from its own seed, so its
  // shape never depends on how many trees came before it. `detailed` trees
  // are built from boughs (see `spruce`), for the nearest ridges; `leans`
  // tilts particular ones, keyed by their index counted from the tip.
  function treeline({ size, gap, clearings, detailed, leans = {} }, { yAt, tipX, layout: { W } }, seed) {
    const stands = fbm(seed, 2);
    let d = '';
    for (let i = 0, back = size * 0.3; tipX - back > -size; i++) {
      const r = rng(seed * 1000 + i);
      back += gap * (0.6 + r() * 0.8);
      const x = tipX - back;
      if (x > W + size || stands(back / 140) < clearings) continue;
      const base = yAt(x) + size * 0.12, h = size * (0.6 + r() * 0.6);
      d += detailed ? spruce(x, base, h, r, { lean: leans[i] || 0 }) : conifer(x, base, h, r);
    }
    return d;
  }

  function decorate(args) {
    if (args.spec.pines) el('path', { d: treeline(args.spec.pines, args, args.spec.seed + 5) }, args.group);
  }

  // Trees standing in the frame. `at` is the trunk's distance in from its
  // edge as [narrow, wide] (negative puts it off-screen). `lean` is in
  // degrees, positive tilting right. `shade` is how far the tree's color is
  // pushed from the nearest land toward black: the giants are the darkest
  // thing in the scene, the smaller spruces a touch lighter. Frame trees
  // shrink with the window (see FRAME_SCALE) and keep their exact shape, so a
  // resize grows or slides them without reshaping. In a sidebar strip the giants stand at the edges with
  // just a sliver of trunk in view, and the smaller leaning spruces stand in
  // front of them near the bottom corners; a wide view shows every trunk.
  const FRAME_TREES = [
    { side: 'left',  at: [-6, 40],    size: 616,  reach: 0.22, bare: 0.3,  lean: 0,  shade: 0.45, seed: 401 },
    { side: 'right', at: [-5, 30],    size: 532,  reach: 0.2,  bare: 0.28, lean: 0,  shade: 0.45, seed: 409 },
    { side: 'left',  at: [34, 170],   size: 300,  reach: 0.24, bare: 0.12, lean: 0,  shade: 0.28, seed: 419 },
    { side: 'right', at: [22, 150],   size: 380,  reach: 0.24, bare: 0.14, lean: 0,  shade: 0.28, seed: 421 },
    { side: 'right', at: [52, 250],   size: 210,  reach: 0.26, bare: 0.1,  lean: 4,  shade: 0.28, seed: 431 },
  ];
  // Frame tree size as [narrow, wide] multipliers: full-size giants would
  // bury a sidebar strip under their lowest boughs.
  const FRAME_SCALE = [0.55, 1];

  // Foreground frame, in front of everything: the dark ground the viewer
  // stands on and trees around the edges — two tall spruces and a few
  // smaller, leaning ones — so the lake is seen through a gap in the trees.
  // Their crowns narrow to points well below the top, keeping the upper sky
  // clear.
  // Each piece's color is the nearest land pushed toward black by its shade.
  const GROUND_SHADE = 0.45;
  function frame() {
    let shaded;
    return {
      build({ layout: { W, H, n }, layer }) {
        shaded = [];
        const scrub = fbm(311, 4);
        const top = H - lerp(34, 60, n);
        const groundY = x => top + (scrub(x / 25) - 0.5) * 22 + (scrub(x / 4) - 0.5) * 5;
        for (const t of FRAME_TREES) {
          const inset = lerp(t.at[0], t.at[1], n), x = t.side === 'left' ? inset : W - inset, base = groundY(x) + 12;
          const size = t.size * lerp(FRAME_SCALE[0], FRAME_SCALE[1], n);
          shaded.push([el('path', { d: spruce(x, base, size, rng(t.seed), t) }, layer), t.shade]);
        }
        let d = `M-4 ${H + 4}`;
        for (let x = -4; x <= W + 4; x += 2) d += `L${x} ${groundY(x).toFixed(1)}`;
        shaded.push([el('path', { d: d + `L${W + 4} ${H + 4}Z` }, layer), GROUND_SHADE]);
      },
      render({ p }) {
        shaded.forEach(([path, shade]) => path.setAttribute('fill', mix(p.land, '#000000', shade)));
      },
    };
  }

  WP.registerScene('mountain-lake', {
    title: 'Mountain Lake',
    palette: PALETTE,
    layout: ({ n }) => ({
      horizon: lerp(620, 500, n),  // far end of the lake; the view from above leaves room for water below
      s: lerp(0.5, 1, n),          // clouds: smaller where a full one wouldn't fit
    }),
    components: () => [
      C.sky(),
      C.stars(),
      C.horizonGlow(),
      C.meteors({ times: [21.8, 23.2, 0.9, 2.3, 3.4, 4.6] }),
      C.contrails({ times: [7.6, 9.4, 11, 12.7, 14.6, 16.4, 18] }),
      C.clouds({ clouds: [
        { phase: 0.12, laps: 2, above: 230, size: 0.8,  seed: 41, opacity: 0.8 },
        { phase: 0.47, laps: 3, above: 200, size: 0.6,  seed: 52, opacity: 0.7 },
        { phase: 0.71, laps: 2, above: 260, size: 0.7,  seed: 63, opacity: 0.75 },
        { phase: 0.93, laps: 3, above: 215, size: 0.5,  seed: 74, opacity: 0.7 },
      ] }),
      C.water(),
      C.ridges({
        layers: layout => [...LAYERS, bank(layout)],
        tipX: (spec, { W, n }) => (spec.tip == null ? W + 200 : lerp(spec.tip[0], spec.tip[1], n) * W),
        decorate,
        fade: 0.6,   // far forest ≈ 54% of the way to the sky color, near slopes 7–9%, the viewer's bank none
      }),
      frame(),
    ],
  });
})();
