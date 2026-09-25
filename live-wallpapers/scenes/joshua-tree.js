// Joshua Tree high desert: an almost flat plain running out to a faint line
// of low hills, with granite boulder formations standing on the far plain and
// Joshua trees, creosote shrubs and smaller boulder piles dotted across it. A
// big Joshua tree and a boulder pile stand close up on the dark ground in
// front of the viewer.
// East (sunrise) is on the left, west (sunset) on the right.
//
// There is no water: the floor is a stack of nearly flat ridge layers whose
// base lines step down to the bottom of the view, each band darker at its
// crest and hazier at its base. Everything is anchored to the right edge or placed by
// distance from it, so a narrow strip trims rather than squeezes. The sun and
// moon are never drawn, and clouds stay low, so UI can sit over the sky.
(() => {
  const WP = window.Wallpaper;
  const { el, lerp, fbm, rng, mix } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors): warm sand and rust by day, a hot pink
  // and orange dusk, and deep indigo nights.
  const PALETTE = [
    { h: 0,    sky: ['#050716', '#0c1130', '#1b1f45'], haze: '#2a2748', mid: '#171633', land: '#07060f', cloud: ['#1f2248', '#151838'], glow: '#3a3570', glowA: 0,    stars: 1   },
    { h: 4.5,  sky: ['#060818', '#101535', '#262650'], haze: '#312d52', mid: '#1b1a3a', land: '#090812', cloud: ['#252850', '#181c40'], glow: '#4a3f80', glowA: 0.1,  stars: 1   },
    { h: 5.6,  sky: ['#1a1c4a', '#453a72', '#b0788e'], haze: '#80647e', mid: '#4a3a5c', land: '#1c1422', cloud: ['#7a6090', '#554878'], glow: '#f0909c', glowA: 0.5,  stars: 0.4 },
    { h: 6.6,  sky: ['#3f5596', '#d88f98', '#ffcf96'], haze: '#e0a88e', mid: '#9a6a6a', land: '#4a2e2e', cloud: ['#ffd6b8', '#f0a0a0'], glow: '#ffd08a', glowA: 1,    stars: 0   },
    { h: 8,    sky: ['#5a9ddc', '#a9d0ec', '#f6e6cc'], haze: '#e6cdb0', mid: '#b88c68', land: '#6e4b35', cloud: ['#ffffff', '#f0ece6'], glow: '#fff0c8', glowA: 0.4,  stars: 0   },
    { h: 12,   sky: ['#3e8fe0', '#86c0ee', '#e4eef2'], haze: '#e8d6bc', mid: '#c29a74', land: '#7a5a40', cloud: ['#ffffff', '#eef2f6'], glow: '#ffffff', glowA: 0.3,  stars: 0   },
    { h: 16,   sky: ['#4a8ad4', '#9cc6e8', '#f6dcb0'], haze: '#ecc9a0', mid: '#b98660', land: '#6a4630', cloud: ['#fff4e0', '#f2dcc4'], glow: '#ffe0a0', glowA: 0.5,  stars: 0   },
    { h: 18.6, sky: ['#40479a', '#e87e6e', '#ffbe6e'], haze: '#e89a78', mid: '#9a5460', land: '#3e2233', cloud: ['#ffbe98', '#ec7e8e'], glow: '#ffb466', glowA: 1,    stars: 0   },
    { h: 19.6, sky: ['#1e2158', '#6e4488', '#e27a80'], haze: '#8a5a80', mid: '#4a3058', land: '#1a1024', cloud: ['#b06a88', '#6a447a'], glow: '#f08878', glowA: 0.6,  stars: 0.3 },
    { h: 20.6, sky: ['#0c1034', '#23265c', '#4a3a74'], haze: '#3c3466', mid: '#221f44', land: '#0b0916', cloud: ['#2e3060', '#1e2250'], glow: '#6a5098', glowA: 0.12, stars: 0.85 },
    { h: 22,   sky: ['#050716', '#0c1130', '#1b1f45'], haze: '#2a2748', mid: '#171633', land: '#07060f', cloud: ['#1f2248', '#151838'], glow: '#3a3570', glowA: 0,    stars: 1   },
  ];

  // ---- Shapes ----
  const f1 = v => v.toFixed(1);
  const subpath = pts => 'M' + pts.map(([x, y]) => `${f1(x)} ${f1(y)}`).join('L') + 'Z';
  // Winds a polygon clockwise on screen, so every piece of a merged silhouette
  // adds to the fill under the nonzero rule instead of cutting a hole.
  function clockwise(pts) {
    let area = 0;
    pts.forEach(([x1, y1], i) => { const [x2, y2] = pts[(i + 1) % pts.length]; area += x1 * y2 - x2 * y1; });
    return area >= 0 ? pts : pts.slice().reverse();
  }

  // Rounded boulder: an ellipse with a lumpy outline and a flattened bottom
  // where it rests.
  function blob(cx, cy, rx, ry, rand) {
    const p = [rand(), rand(), rand()].map(v => v * Math.PI * 2);
    const pts = [];
    for (let i = 0; i < 24; i++) {
      const a = (i / 24) * Math.PI * 2;
      const r = 1 + 0.06 * Math.sin(2 * a + p[0]) + 0.05 * Math.sin(3 * a + p[1]) + 0.03 * Math.sin(5 * a + p[2]);
      pts.push([cx + Math.cos(a) * rx * r, Math.min(cy + Math.sin(a) * ry * r, cy + ry * 0.8)]);
    }
    return pts;
  }

  // Granite pile: rows of rounded boulders, each row fewer and smaller,
  // stacked into a mound about `size` wide standing on `base`. A solid core
  // behind each row fills the wedges between neighbouring boulders, which
  // would otherwise let the sky show through the pile.
  function boulderPile(x, base, size, rand) {
    const pieces = [];
    let rowY = base, rowW = size;
    const rows = 2 + Math.floor(rand() * 2);
    for (let k = 0; k < rows; k++) {
      const count = Math.max(1, rows - k + Math.floor(rand() * 2));
      const bw = rowW / count;
      const coreTop = rowY - size * 0.18, half = rowW * 0.42;
      pieces.push([[x - half, rowY], [x - half * 0.8, coreTop], [x + half * 0.8, coreTop], [x + half, rowY]]);
      for (let i = 0; i < count; i++) {
        const cx = x - rowW / 2 + bw * (i + 0.5) + (rand() - 0.5) * bw * 0.3;
        const rx = bw * (0.55 + rand() * 0.2), ry = rx * (0.6 + rand() * 0.35);
        pieces.push(blob(cx, rowY - ry * 0.85, rx, ry, rand));
      }
      rowY -= size * (0.22 + rand() * 0.08);
      rowW *= 0.6 + rand() * 0.15;
    }
    return pieces.map(p => subpath(clockwise(p))).join('');
  }

  // Creosote shrub: a low, lumpy dome.
  const shrub = (x, base, size, rand) => subpath(clockwise(blob(x, base - size * 0.3, size * 0.6, size * 0.4, rand)));

  // Tapered limb from (x0, y0) to (x1, y1), half-widths w0 → w1, with shaggy
  // edges like the dead leaves that clad a Joshua tree's trunk and branches.
  function limb(x0, y0, x1, y1, w0, w1, rand) {
    const len = Math.hypot(x1 - x0, y1 - y0) || 1, nx = -(y1 - y0) / len, ny = (x1 - x0) / len;
    const steps = 5, left = [], right = [];
    for (let i = 0; i <= steps; i++) {
      const u = i / steps, x = lerp(x0, x1, u), y = lerp(y0, y1, u), w = lerp(w0, w1, u);
      const shag = i % 2 ? 1 + rand() * 0.35 : 0.9;
      left.push([x + nx * w * shag, y + ny * w * shag]);
      right.push([x - nx * w * shag, y - ny * w * shag]);
    }
    return [...left, ...right.reverse()];
  }

  // Round knot filling a joint, where straight limb segments meeting at an
  // angle would otherwise leave a wedge of background between them.
  const knot = (cx, cy, r) => Array.from({ length: 12 }, (_, i) => {
    const a = (i / 12) * Math.PI * 2;
    return [cx + Math.cos(a) * r, cy + Math.sin(a) * r];
  });

  // Leaf rosette at a branch tip: a starburst of stiff, pointed leaves aimed
  // along the branch (angle `ang`, 0 = up), longer on the outward side, with
  // shorter drooping dead leaves underneath.
  function rosette(cx, cy, R, ang, rand) {
    const n = 18, pts = [];
    for (let i = 0; i < n; i++) {
      const a = (i / n) * Math.PI * 2;
      const facing = Math.cos(a);              // 1 = along the branch, -1 = back toward it
      const tip = R * (0.55 + 0.45 * Math.max(0, facing) + rand() * 0.3);
      const inner = R * 0.28, mid = a + Math.PI / n;
      pts.push([cx + Math.sin(a + ang) * tip, cy - Math.cos(a + ang) * tip]);
      pts.push([cx + Math.sin(mid + ang) * inner, cy - Math.cos(mid + ang) * inner]);
    }
    return pts;
  }

  // Directions below are angles from straight up (0), clockwise, so a point
  // `len` along angle `a` from (x, y) is (x + sin a · len, y − cos a · len).
  const along = (x, y, a, len) => [x + Math.sin(a) * len, y - Math.cos(a) * len];

  // A single thin leaf or fiber from (x, y) along angle `a`, `w` wide at the
  // base and bending by `curl` radians toward its tip.
  function needle(x, y, a, len, w, curl) {
    const px = Math.cos(a) * w, py = Math.sin(a) * w;
    const [mx, my] = along(x, y, a + curl * 0.5, len * 0.55), [tx, ty] = along(x, y, a + curl, len);
    return [[x - px, y - py], [mx - px * 0.45, my - py * 0.45], [tx, ty], [mx + px * 0.45, my + py * 0.45], [x + px, y + py]];
  }

  // Close-up rosette, as in life: a dense core bristling with thin, slightly
  // curving leaves at uneven angles and lengths, longest where the branch
  // points, and a skirt of dead leaves drooping from the branch end below it.
  function hairyRosette(cx, cy, R, ang, rand) {
    const pieces = [knot(cx, cy, R * 0.3)];
    for (let i = 0, n = 56; i < n; i++) {
      const a = ang + (i / n) * Math.PI * 2 + (rand() - 0.5) * 0.35;
      const facing = Math.cos(a - ang);        // 1 = along the branch, -1 = back toward it
      const len = R * (0.45 + 0.55 * Math.max(0, facing) + rand() * 0.45) * (facing < -0.3 ? 0.7 : 1);
      const [bx, by] = along(cx, cy, a, R * 0.18);
      pieces.push(needle(bx, by, a, len, R * (0.02 + rand() * 0.02), (rand() - 0.5) * 0.4));
    }
    for (let i = 0; i < 18; i++) {
      const [bx, by] = along(cx, cy, ang + Math.PI + (rand() - 0.5) * 0.6, R * (0.2 + rand() * 0.6));
      pieces.push(needle(bx, by, Math.PI + (rand() - 0.5) * 1.1, R * (0.35 + rand() * 0.45), R * 0.018, (rand() - 0.5) * 0.3));
    }
    return pieces;
  }

  // Dead leaves hanging off a close-up limb's sides: thin fibers pointing
  // mostly down, splayed a little outward, at random spots along its length.
  function fibers(x0, y0, x1, y1, w0, w1, rand) {
    const len = Math.hypot(x1 - x0, y1 - y0) || 1, nx = -(y1 - y0) / len, ny = (x1 - x0) / len;
    const out = [];
    for (let i = 0; i < 14; i++) {
      const u = rand(), side = i % 2 ? 1 : -1, w = lerp(w0, w1, u);
      const x = lerp(x0, x1, u) + nx * side * w * 0.85, y = lerp(y0, y1, u) + ny * side * w * 0.85;
      const vx = nx * side * 0.45, vy = ny * side * 0.45 + 0.55;
      out.push(needle(x, y, Math.atan2(vx, -vy) + (rand() - 0.5) * 0.5, w * (0.5 + rand() * 0.7), w * 0.06, (rand() - 0.5) * 0.3));
    }
    return out;
  }

  // Joshua tree: a shaggy trunk that forks once or twice into crooked
  // branches, each ending in a rosette; about one in five is a young tree, a
  // bare trunk with a single rosette. Roughly `h` tall on `base` at x.
  // `mature` forces a full crown: at least three main branches, each forking
  // up to twice (for a close-up tree that must read as a Joshua tree).
  // `detailed` draws close-up foliage: hairy rosettes and fiber-clad limbs
  // (see `hairyRosette`, `fibers`); distant trees keep simple starbursts,
  // since hair-thin leaves vanish at their size.
  function joshua(x, base, h, rand, { mature = false, detailed = false } = {}) {
    const pieces = [];
    const addLimb = (x0, y0, x1, y1, w0, w1) => {
      pieces.push(limb(x0, y0, x1, y1, w0, w1, rand));
      if (detailed) pieces.push(...fibers(x0, y0, x1, y1, w0, w1, rand));
    };
    const addRosette = (cx, cy, R, ang) => {
      if (detailed) pieces.push(...hairyRosette(cx, cy, R, ang, rand));
      else pieces.push(rosette(cx, cy, R, ang, rand));
    };
    const young = !mature && rand() < 0.2;
    const trunkH = h * (young ? 0.55 + rand() * 0.2 : 0.3 + rand() * 0.25), tw = h * 0.045;
    const tx = x + (rand() - 0.5) * 0.15 * trunkH, ty = base - trunkH;
    addLimb(x, base, tx, ty, tw, tw * 0.8);
    pieces.push(knot(tx, ty, tw * 0.85));
    // A branch: two segments with a bend, then either a fork or a rosette.
    const grow = (x0, y0, ang, len, w, forks) => {
      const bend = (rand() - 0.5) * 0.5;
      const mx = x0 + Math.sin(ang) * len * 0.5, my = y0 - Math.cos(ang) * len * 0.5;
      const a2 = ang + bend, ex = mx + Math.sin(a2) * len * 0.5, ey = my - Math.cos(a2) * len * 0.5;
      addLimb(x0, y0, mx, my, w, w * 0.85);
      pieces.push(knot(mx, my, w * 0.85));
      addLimb(mx, my, ex, ey, w * 0.85, w * 0.7);
      if (forks > 0 && rand() < 0.75) {
        pieces.push(knot(ex, ey, w * 0.75));
        const n = rand() < 0.3 ? 3 : 2;
        for (let i = 0; i < n; i++) {
          grow(ex, ey, a2 + lerp(-0.7, 0.7, i / (n - 1)) + (rand() - 0.5) * 0.3, len * (0.6 + rand() * 0.25), w * 0.75, forks - 1);
        }
      } else {
        addRosette(ex, ey, h * 0.1 * (0.8 + rand() * 0.4), a2);
      }
    };
    if (young) {
      addRosette(tx, ty, h * 0.14, 0);
    } else {
      const n = mature ? 3 + Math.floor(rand() * 2) : rand() < 0.35 ? 3 : 2;
      for (let i = 0; i < n; i++) {
        grow(tx, ty, lerp(-0.8, 0.8, i / (n - 1)) + (rand() - 0.5) * 0.4, h * (0.3 + rand() * 0.15), tw * 0.8, mature || rand() < 0.5 ? 2 : 1);
      }
    }
    return pieces.map(p => subpath(clockwise(p))).join('');
  }

  // Items scattered along a band's crest, placed from its tip inland so they
  // stay put as a resize trims the band, thinned into groups by slow noise.
  // Each item draws from its own seed, so its shape never depends on how many
  // came before it. `spread` drops items up to that far below the crest.
  function scatter({ size, gap, clearings = 0, spread = 0 }, { yAt, tipX, layout: { W } }, seed, draw) {
    const groups = fbm(seed, 2);
    let d = '';
    for (let i = 0, back = size * 0.5; tipX - back > -size * 2; i++) {
      const r = rng(seed * 1000 + i);
      back += gap * (0.5 + r());
      const x = tipX - back;
      if (x > W + size * 2 || groups(back / 160) < clearings) continue;
      const s = size * (0.6 + r() * 0.7);
      d += draw(x, yAt(x) + s * 0.04 + r() * spread, s, r);
    }
    return d;
  }

  // ---- Layers ----
  // Far to near (see `ridges` for the fields); all run past the right edge.
  // The floor is nearly flat, so band crests crowd toward the horizon the way
  // a plain does from standing height; `crest` is each band's top below the
  // horizon and `water` its base, which reaches at least 5 units below the
  // next band's crest (crest noise can lift a crest ~2 units; any gap would
  // show sky through the ground). Scene-only fields, each { size, gap,
  // clearings, spread } for `scatter`: `joshuas`, `shrubs`; and `piles`,
  // boulder formations placed `back` units in from the right-edge anchor as
  // [narrow, wide] with a `size` and seed.
  const LAYERS = layout => {
    const floor = layout.H - layout.horizon;   // height from the horizon to the bottom edge
    return [
      // A faint line of low hills on the horizon.
      { depth: 0.95, crest: -6, water: 6, seed: 501, rough: 0.3, wavelength: 300, texture: 0.05 },
      // The far plain, with granite formations standing on it.
      { depth: 0.8, crest: 1, water: 12, seed: 521, rough: 0.05, wavelength: 500,
        shrubs: { size: 2, gap: 6, spread: 4 },
        piles: [{ back: [230, 520], size: 8, seed: 541 }, { back: [330, 1120], size: 11, seed: 543 }, { back: [440, 1520], size: 6, seed: 547 }] },
      { depth: 0.66, crest: 5, water: 40, seed: 533, rough: 0.05, wavelength: 500,
        joshuas: { size: 8, gap: 18, clearings: 0.3 }, shrubs: { size: 3, gap: 8, spread: 10 },
        piles: [{ back: [290, 820], size: 6, seed: 549 }] },
      { depth: 0.5, crest: 22, water: 130, seed: 547, rough: 0.05, wavelength: 500,
        joshuas: { size: 18, gap: 44, clearings: 0.25 }, shrubs: { size: 6, gap: 16, spread: 24 },
        piles: [{ back: [480, 1380], size: 14, seed: 553 }] },
      { depth: 0.3, crest: 110, water: floor, seed: 557, rough: 0.05, wavelength: 500,
        joshuas: { size: 45, gap: 120, clearings: 0.2 }, shrubs: { size: 14, gap: 36, spread: 60 },
        piles: [{ back: [260, 1250], size: 30, seed: 563 }] },
    ].map(({ crest, ...spec }) => ({ len: 4000, pk: 0.5, r0: 1, shelf: 1, foam: false, texture: 0.01, h: spec.water - crest, ...spec }));
  };

  function decorate(args) {
    const { spec, group, yAt, tipX, layout: { n } } = args;
    let d = '';
    if (spec.shrubs) d += scatter(spec.shrubs, args, spec.seed + 3, shrub);
    if (spec.joshuas) d += scatter(spec.joshuas, args, spec.seed + 5, joshua);
    for (const pile of spec.piles || []) {
      const x = tipX - lerp(pile.back[0], pile.back[1], n);
      d += boulderPile(x, yAt(x) + pile.size * 0.08, pile.size, rng(pile.seed));
    }
    if (d) el('path', { d }, group);
  }

  // ---- Foreground ----
  // Close-up pieces on the ground in front of the viewer, drawn in order, so
  // farther ones come first. `at` is the distance in from the piece's edge as
  // [narrow, wide]; `lift` stands a piece back from the viewer, raising its
  // base above the ground line; sizes shrink with the window by FRAME_SCALE
  // and each piece keeps its exact shape, so a resize grows or slides it
  // without reshaping. `shade` pushes the nearest land color toward black —
  // less for pieces farther back. Trees come in three distances like the
  // lake's frame: the big close-up tree, a mid-size pair behind it, and a
  // smaller pair farther out on the plain.
  const FRAME = [
    { kind: 'joshua', side: 'left',  at: [-70, 620], lift: 48, size: 150, shade: 0.1,  seed: 631, mature: true },
    { kind: 'joshua', side: 'right', at: [-90, 820], lift: 54, size: 130, shade: 0.1,  seed: 637, mature: true },
    { kind: 'joshua', side: 'right', at: [4, 420],   lift: 20, size: 280, shade: 0.28, seed: 621, mature: true },
    { kind: 'joshua', side: 'left',  at: [-60, 470], lift: 24, size: 220, shade: 0.28, seed: 627, mature: true },
    { kind: 'joshua', side: 'left',  at: [34, 150],  size: 455, shade: 0.42, seed: 601, mature: true },
    { kind: 'pile',   side: 'right', at: [-10, 170], size: 160, shade: 0.45, seed: 607 },
    { kind: 'shrub',  side: 'left',  at: [95, 330], size: 40,  shade: 0.4,  seed: 611 },
    { kind: 'shrub',  side: 'right', at: [80, 380], size: 55,  shade: 0.4,  seed: 613 },
  ];
  const FRAME_SCALE = [0.6, 1];
  const GROUND_SHADE = 0.45;
  const DRAW = { joshua, pile: boulderPile, shrub };

  function frame() {
    let shaded;
    return {
      build({ layout: { W, H, n }, layer }) {
        shaded = [];
        const scrub = fbm(617, 4);
        const top = H - lerp(30, 52, n);
        const groundY = x => top + (scrub(x / 30) - 0.5) * 16 + (scrub(x / 5) - 0.5) * 4;
        const k = lerp(FRAME_SCALE[0], FRAME_SCALE[1], n);
        for (const p of FRAME) {
          const inset = lerp(p.at[0], p.at[1], n), x = p.side === 'left' ? inset : W - inset;
          shaded.push([el('path', { d: DRAW[p.kind](x, groundY(x) + 6 - (p.lift || 0) * k, p.size * k, rng(p.seed), { detailed: true, ...p }) }, layer), p.shade]);
        }
        let d = `M-4 ${H + 4}`;
        for (let x = -4; x <= W + 4; x += 2) d += `L${x} ${f1(groundY(x))}`;
        shaded.push([el('path', { d: d + `L${W + 4} ${H + 4}Z` }, layer), GROUND_SHADE]);
      },
      render({ p }) {
        shaded.forEach(([path, shade]) => path.setAttribute('fill', mix(p.land, '#000000', shade)));
      },
    };
  }

  WP.registerScene('joshua-tree', {
    title: 'Joshua Tree',
    palette: PALETTE,
    layout: ({ n }) => ({
      horizon: lerp(640, 560, n),  // low in a tall strip so the big desert sky stays open
      s: lerp(0.5, 1, n),          // clouds: smaller where a full one wouldn't fit
    }),
    components: () => [
      C.sky(),
      // Dark desert skies: more stars than the coast or the lake.
      C.stars({ perWidth: 260 / 1600, min: 60 }),
      C.horizonGlow(),
      C.meteors({ times: [21.5, 22.9, 0.4, 1.7, 3.1, 4.4, 5.1] }),
      C.contrails({ times: [7.8, 9.9, 12.2, 14.5, 16.8] }),
      C.clouds({ clouds: [
        { phase: 0.2,  laps: 2, above: 300, size: 0.6, seed: 91, opacity: 0.7 },
        { phase: 0.65, laps: 3, above: 260, size: 0.5, seed: 97, opacity: 0.65 },
      ] }),
      C.ridges({
        layers: LAYERS,
        tipX: (spec, { W }) => W + 200,
        decorate,
        fade: 0.6,   // horizon hills ≈ 54% of the way to the sky color, nearest band ≈ 5%
      }),
      frame(),
    ],
  });
})();
