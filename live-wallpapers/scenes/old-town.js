// Old town rooftops in the Prague manner, seen from a high balcony: a wide
// sky over a sea of tiled roofs — gables, hips, dormers, skylights and
// chimneys — on pastel houses crowded at every angle, running off to a hazy
// horizon, with a Gothic church spire, a clock tower and copper domes rising
// out of it. Every building is a real box with a roof, but painted as flat
// planes of color, so it reads as an impressionistic sketch: each face takes
// its paint, the light it catches from the sun's side, the night and the
// haze of distance. From about 6 pm the windows light up one by one and
// mostly go dark around midnight, while the public buildings stay lit until
// dawn; the clock keeps the scene's time. The viewer stands on a balcony
// whose dark wrought-iron railing runs across the bottom, with potted
// flowers on its floor. East (sunrise) is on the left, west on the right.
//
// The town is laid out on the ground in rows of blocks, each block turned
// its own way and each house a little more, all seeded by row, block and
// place in the block, so a resize only shows more or less of the same town.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, lerp, smooth, clamp01, rng, mix, skyAt, silhouette, subpath, lightSide } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors). sky: top/mid/horizon; cloud: cloud tops
  // and bottoms (also contrails); haze: the far air; glow: horizon glow with
  // glowA strength; light: the color the daylight tints every painted
  // surface, by lightA; dim: how far surfaces sink toward night blue as the
  // light goes; stars: night visibility.
  const PALETTE = [
    { h: 0,    sky: ['#060a1a', '#0e1532', '#1e2448'], cloud: ['#1e2550', '#151b3e'], haze: '#262c52', glow: '#3a3f7a', glowA: 0,    light: '#8a96c8', lightA: 0.2,  dim: 0.88, stars: 1   },
    { h: 4.5,  sky: ['#070b1c', '#111838', '#252c58'], cloud: ['#232b56', '#171d42'], haze: '#2a3060', glow: '#4a4a8a', glowA: 0.1,  light: '#8a96c8', lightA: 0.2,  dim: 0.88, stars: 1   },
    { h: 5.6,  sky: ['#1a2250', '#3e3e78', '#a27a9c'], cloud: ['#6a5f94', '#4a4478'], haze: '#6a5a8e', glow: '#e48aa0', glowA: 0.45, light: '#c8a0c0', lightA: 0.35, dim: 0.6,  stars: 0.4 },
    { h: 6.6,  sky: ['#3a4a8c', '#c47a9c', '#ffb487'], cloud: ['#ffc7b0', '#e28fa6'], haze: '#c090b0', glow: '#ffcf86', glowA: 0.95, light: '#ffb888', lightA: 0.4,  dim: 0.25, stars: 0   },
    { h: 8,    sky: ['#5d9bd6', '#a2c8e6', '#f3e6d4'], cloud: ['#ffffff', '#e2e8f0'], haze: '#c8ccd4', glow: '#fff0c8', glowA: 0.4,  light: '#fff0d8', lightA: 0.2,  dim: 0.06, stars: 0   },
    { h: 12,   sky: ['#4a8ed4', '#8cbde6', '#dde8ee'], cloud: ['#ffffff', '#dfe6ee'], haze: '#d0d6dc', glow: '#ffffff', glowA: 0.3,  light: '#ffffff', lightA: 0.1,  dim: 0,    stars: 0   },
    { h: 16,   sky: ['#4f89cc', '#96bfe2', '#f0dcbc'], cloud: ['#fff6e8', '#ead8c8'], haze: '#d4ccc4', glow: '#ffe2a8', glowA: 0.45, light: '#ffe8c0', lightA: 0.2,  dim: 0.04, stars: 0   },
    { h: 18.6, sky: ['#4a4c94', '#e27c78', '#ffc27a'], cloud: ['#ffc0a0', '#e6809a'], haze: '#d09a9c', glow: '#ffc070', glowA: 1,    light: '#ff9a5a', lightA: 0.45, dim: 0.22, stars: 0   },
    { h: 19.6, sky: ['#1d2357', '#6c4987', '#e2828a'], cloud: ['#b0708e', '#6a4a7c'], haze: '#7e5a8e', glow: '#f08a80', glowA: 0.55, light: '#b88aa8', lightA: 0.35, dim: 0.6,  stars: 0.3 },
    { h: 20.6, sky: ['#0c1132', '#22295b', '#463b72'], cloud: ['#2e3262', '#1e2350'], haze: '#383668', glow: '#6a5a9a', glowA: 0.12, light: '#8a90c0', lightA: 0.25, dim: 0.82, stars: 0.85 },
    { h: 22,   sky: ['#060a1a', '#0e1532', '#1e2448'], cloud: ['#1e2550', '#151b3e'], haze: '#262c52', glow: '#3a3f7a', glowA: 0,    light: '#8a96c8', lightA: 0.2,  dim: 0.88, stars: 1   },
  ];

  // Paints, before light, night and distance: facades, then roofs (tile,
  // darker tile, slate, copper), then stone and chimney render.
  const PAINTS = ['#eadcc0', '#e2b86e', '#e0a088', '#f0e6d8', '#d8c8a0', '#e8b8b0',
                  '#c4663c', '#a8502e', '#5a5e68', '#6a9a86',
                  '#d4c19c', '#dcd0c0'];
  const FACADES = 6, TILE = 6, TILE2 = 7, SLATE = 8, COPPER = 9, STONE = 10, RENDER = 11, STREET = '#6a5c50', GLASS = '#2c3440';
  // Lamp colors of lit windows, from warm orange to near white.
  const LAMPS = ['#ffc062', '#ffd49a', '#ffe6c0'];
  const NIGHT = '#0b0e1c';
  // How far the farthest surfaces blend into the sky behind them by day.
  const FADE = 0.8;

  const f1 = v => v.toFixed(1);
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  // A face's color in this light: its paint, lit or shaded by `k` (how
  // squarely it meets the light, 0–1) — lit faces take the light's tint,
  // shaded ones cool toward the sky — then sunk toward night blue.
  const shaded = (p, paint, k) => {
    const lit = mix(paint, p.light, p.lightA), shade = mix(mix(paint, p.sky[1], 0.3), '#000000', 0.3);
    return mix(mix(shade, lit, k), NIGHT, p.dim);
  };
  // Blends a color with distance (`d`, 0 near to 1 far) toward the sky at
  // its height `y`; the blend mostly lifts at night, so the far city stays
  // dark against the sky.
  const hazed = (p, color, d, y) => mix(color, skyAt(p, y, WP.util.H), FADE * d * d * (1 - 0.8 * p.stars));

  // ---- Camera ----
  // A level camera EYE meters up with focal length F (scene units), so walls
  // stay upright like a painter's. World x runs right, y up, z away from
  // the viewer, in meters; the ground is y = 0 and its far edge meets the
  // layout's `horizon`.
  const F = 720, EYE = 45;
  const camera = ({ W, horizon }) => ({
    at: ([x, y, z]) => [W / 2 + (F * x) / z, horizon + (F * (EYE - y)) / z],
    // Scene units per meter at distance z.
    scale: z => F / z,
    // Half-width of the ground in view at distance z, with a margin.
    reach: z => ((W / 2 + 60) * z) / F,
  });

  // Faces are colored by which way they point: walls and pitched roof
  // planes by the compass direction of their normal in BINS steps (bin 0
  // faces the viewer), flat roofs straight up.
  const RP = (40 * Math.PI) / 180, RS = Math.sin(RP), RC = Math.cos(RP), BINS = 12;
  const binOf = n => (((Math.round(Math.atan2(n[0], -n[2]) / ((2 * Math.PI) / BINS)) % BINS) + BINS) % BINS);
  const binNormal = (kind, bin) => {
    const a = (bin * 2 * Math.PI) / BINS;
    return kind === 'w' ? [Math.sin(a), 0, -Math.cos(a)] : kind === 'r' ? [RS * Math.sin(a), RC, -RS * Math.cos(a)] : [0, 1, 0];
  };
  // Local normals: walls front, back, left, right; roof planes the same way
  // at the roof pitch; and up.
  const N = {
    f: [0, 0, -1], b: [0, 0, 1], l: [-1, 0, 0], r: [1, 0, 0],
    rf: [0, RC, -RS], rb: [0, RC, RS], rl: [-RS, RC, 0], rr: [RS, RC, 0], u: [0, 1, 0],
  };

  // Distance bands, for haze: BANDS steps from the nearest row to Z_FAR on a
  // log scale, so the near town gets as many steps as the far city.
  const Z_NEAR = 60, Z_FAR = 1400, BANDS = 8;
  const bandOf = z => Math.max(0, Math.min(BANDS - 1, Math.floor((Math.log(z / Z_NEAR) / Math.log(Z_FAR / Z_NEAR)) * BANDS)));
  const bandZ = b => Z_NEAR * (Z_FAR / Z_NEAR) ** ((b + 0.5) / BANDS);

  // ---- Window lights ----
  // Homes' windows share SLOTS lighting schedules. Most are an evening:
  // lights on from 5:30 pm and off around midnight, a fifth of them night
  // owls going to bed anywhere from 1 to 5:30 am, the evening often broken
  // into stretches as a room goes dark for a while and lights up again. A
  // few are someone up only in the small hours, some add an early morning,
  // and the odd flat stays dark. Public buildings (churches, towers, domes)
  // keep their own schedule, PUBLIC: lit from 7 pm to 6 am. Hours past
  // midnight count on from 24, so an evening never wraps.
  const SLOTS = 40, PUBLIC = SLOTS, SWITCH_H = 0.05;
  function schedule(r) {
    r(); r();   // neighbouring seeds start with near-identical draws; skip them so schedules differ
    const spans = [], kind = r();
    if (kind < 0.04) return spans;
    if (kind < 0.12) {
      const on = 24.3 + r() * 3;
      spans.push([on, on + 0.3 + r() * 1.5]);
    } else {
      const end = r() < 0.2 ? 25 + r() * 4.5 : 22.8 + r() * 1.9;
      for (let on = 17.5 + r() * 2.3; on < end;) {
        // Each stretch is either the last, running on to bedtime, or ends
        // for a while before the room lights up again.
        const off = r() < 0.5 ? end : Math.min(end, on + 0.6 + r() * 3);
        spans.push([on, off]);
        on = off + 0.2 + r() * 1.2;
      }
    }
    if (r() < 0.3) {
      const on = 5.6 + r() * 1.4;
      spans.push([on, on + 0.3 + r()]);
    }
    return spans;
  }
  const SCHEDULES = [...Array.from({ length: SLOTS }, (_, s) => schedule(rng(7001 + s * 97))), [[19, 30]]];
  const litAt = (h, spans) => Math.max(0, ...spans.map(([on, off]) => {
    const t = on >= 12 && h < 12 ? h + 24 : h;
    return smooth(clamp01((t - on) / SWITCH_H)) * smooth(clamp01((off - t) / SWITCH_H));
  }));

  // ---- Street glow ----
  // Shop windows and street lamps light the lower facades from between the
  // houses: coming on from 5 pm as the dusk deepens, on until midnight, then
  // going out gradually by 1 am. Each of STREETS groups of streets starts
  // going out at its own time, so the town dims unevenly. The busy old core
  // (around CORE, in meters on the ground) is lit brightest, the ring around
  // it less and the outskirts least: CORE_LIGHT by level, outskirts first.
  const STREETS = 3, STREET_LIGHT = '#ffb468', FLOOD_LIGHT = '#ffdca8', CORE = [0, 380], CORE_LIGHT = [0.4, 0.7, 1];
  const coreLevel = (x, z) => {
    const dist = Math.hypot(x / 1.5, z - CORE[1]);
    return dist < 180 ? 2 : dist < 380 ? 1 : 0;
  };
  const streetGlow = (h, street) => {
    const t = h < 12 ? h + 24 : h, out = 23.7 + street * 0.35;
    return smooth(clamp01((t - 17) / 0.6)) * (1 - smooth(clamp01((t - out) / (25 - out))));
  };

  // ---- Sketches ----
  // A frame turns a building's local coordinates (x along its street front,
  // z back from it) by `angle` about the vertical through (cx, cz).
  const frame = (cx, cz, angle) => {
    const c = Math.cos(angle), s = Math.sin(angle);
    return { point: ([x, y, z]) => [cx + x * c - z * s, y, cz + x * s + z * c], normal: ([x, y, z]) => [x * c - z * s, y, x * s + z * c] };
  };
  // One building's (or landmark part's) faces on screen, each tagged with a
  // stage — walls, street glow, roof, roof details, window glass, lit
  // windows — and a class naming its paint, orientation and distance band;
  // one style sheet colors every class (see `town`). Faces turned away from
  // the viewer are dropped.
  function sketch(cam, T, band) {
    const faces = [];
    return {
      faces,
      face(stage, paint, kind, pts, n) {
        const world = pts.map(T.point), normal = T.normal(n);
        if (world.some(p => p[2] < 4)) return;
        const [x, y, z] = world[0];
        if (dot(normal, [-x, EYE - y, -z]) <= 0) return;
        faces.push([stage, `p${paint}${kind}${kind === 'u' ? 0 : binOf(normal)}b${band}`, world.map(cam.at)]);
      },
      // A shape already on screen (domes), facing `bin`.
      flat(stage, paint, kind, bin, pts) { faces.push([stage, `p${paint}${kind}${bin}b${band}`, pts]); },
      // A window: dark glass (unless `glass` is false), and lit on schedule
      // `slot` (never, for -1).
      window(pts, n, slot, glass = true) {
        const world = pts.map(T.point), normal = T.normal(n), [x, y, z] = world[0];
        if (world.some(p => p[2] < 4) || dot(normal, [-x, EYE - y, -z]) <= 0) return;
        const screen = world.map(cam.at);
        if (glass) faces.push([3, `g${band}`, screen]);
        if (slot >= 0) faces.push([4, `s${slot}`, screen]);
      },
      // Light washing up a wall from below, drawn over the walls and under
      // the roofs: street glow (`sg`, see `streetGlow`) or a public
      // building's floodlight (`fl`). `light` names the class without its band.
      glow(pts, n, light) {
        const world = pts.map(T.point), normal = T.normal(n), [x, y, z] = world[0];
        if (world.some(p => p[2] < 4) || dot(normal, [-x, EYE - y, -z]) <= 0) return;
        faces.push([0.5, `${light}b${band}`, world.map(cam.at)]);
      },
    };
  }
  // Draws faces in order into `parent`, merging runs of one class into one
  // path; records every class used.
  function painter(parent, pre, used) {
    let cls = null, list = [];
    const flush = () => {
      if (list.length) {
        el('path', { d: silhouette(list), class: pre + cls }, parent);
        used.add(cls);
      }
      list = [];
    };
    return {
      draw(c, pts) {
        if (c !== cls) { flush(); cls = c; }
        list.push(pts);
      },
      flush,
    };
  }
  const byStage = (a, b) => a[0] - b[0] || (a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0);

  // ---- Buildings ----
  // One building on the local footprint x0–x1, z0–z1: 3–6 stories under one
  // of four roofs — a gable with its ridge along the street (a long tiled
  // face toward it, with dormers and skylights), a gable with its ridge
  // running back (a pointed gable on the street), a hipped roof, or a flat
  // one. With `detail` it gets dormers, skylights and chimneys. `windows`
  // ({ glass, gap }) sets rows of windows on every wall, one per `gap`
  // meters along it, with dark glass by day unless `glass` is false (farther
  // off, where it would be specks, they only show once lit). With `lit`
  // ({ level }, see `coreLevel`) its walls catch the street glow at night.
  function building(sk, [x0, x1, z0, z1], r, { detail, windows, lit }) {
    const w = x1 - x0, d = z1 - z0, xm = (x0 + x1) / 2, zm = (z0 + z1) / 2;
    const floors = 3 + Math.floor(r() * 4), h = floors * 3.3 + 1 + r();
    const wall = Math.floor(r() * FACADES), rp = r();
    const roof = rp < 0.55 ? TILE : rp < 0.8 ? TILE2 : rp < 0.96 ? SLATE : COPPER;
    const t = r();
    const type = t < 0.07 ? 'flat' : t < 0.5 ? 'x' : t < 0.8 || w < d ? 'z' : 'hip';
    const rise = type === 'z' ? Math.min(7, (w / 2) * Math.tan(RP)) : type === 'flat' ? 0 : Math.min(6, (d / 2) * Math.tan(RP));
    const yr = h + rise, e = d / 2;
    // Each building's flats follow eight schedules, so it lights up a room
    // at a time rather than all at once.
    const slots = Array.from({ length: 8 }, () => Math.floor(r() * SLOTS));
    const anySlot = () => slots[Math.floor(r() * slots.length)];

    // Walls, the gable ends pointed where the ridge meets them.
    const endGable = type === 'x', frontGable = type === 'z';
    sk.face(0, wall, 'w', endGable ? [[x0, 0, z0], [x0, 0, z1], [x0, h, z1], [x0, yr, zm], [x0, h, z0]] : [[x0, 0, z0], [x0, 0, z1], [x0, h, z1], [x0, h, z0]], N.l);
    sk.face(0, wall, 'w', endGable ? [[x1, 0, z0], [x1, h, z0], [x1, yr, zm], [x1, h, z1], [x1, 0, z1]] : [[x1, 0, z0], [x1, h, z0], [x1, h, z1], [x1, 0, z1]], N.r);
    sk.face(0, wall, 'w', frontGable ? [[x0, 0, z0], [x1, 0, z0], [x1, h, z0], [xm, yr, z0], [x0, h, z0]] : [[x0, 0, z0], [x1, 0, z0], [x1, h, z0], [x0, h, z0]], N.f);
    sk.face(0, wall, 'w', frontGable ? [[x1, 0, z1], [x0, 0, z1], [x0, h, z1], [xm, yr, z1], [x1, h, z1]] : [[x1, 0, z1], [x0, 0, z1], [x0, h, z1], [x1, h, z1]], N.b);
    if (lit) {
      const glow = `sg${Math.floor(r() * STREETS)}${lit.level}`, gh = Math.min(h, 10);
      sk.glow([[x0, 0, z0], [x1, 0, z0], [x1, gh, z0], [x0, gh, z0]], N.f, glow);
      sk.glow([[x1, 0, z1], [x0, 0, z1], [x0, gh, z1], [x1, gh, z1]], N.b, glow);
      sk.glow([[x0, 0, z1], [x0, 0, z0], [x0, gh, z0], [x0, gh, z1]], N.l, glow);
      sk.glow([[x1, 0, z0], [x1, 0, z1], [x1, gh, z1], [x1, gh, z0]], N.r, glow);
    }
    // Roof.
    if (type === 'x') {
      sk.face(1, roof, 'r', [[x0, h, z0], [x1, h, z0], [x1, yr, zm], [x0, yr, zm]], N.rf);
      sk.face(1, roof, 'r', [[x1, h, z1], [x0, h, z1], [x0, yr, zm], [x1, yr, zm]], N.rb);
    } else if (type === 'z') {
      sk.face(1, roof, 'r', [[x0, h, z0], [xm, yr, z0], [xm, yr, z1], [x0, h, z1]], N.rl);
      sk.face(1, roof, 'r', [[xm, yr, z0], [x1, h, z0], [x1, h, z1], [xm, yr, z1]], N.rr);
    } else if (type === 'hip') {
      sk.face(1, roof, 'r', [[x0, h, z0], [x1, h, z0], [x1 - e, yr, zm], [x0 + e, yr, zm]], N.rf);
      sk.face(1, roof, 'r', [[x1, h, z1], [x0, h, z1], [x0 + e, yr, zm], [x1 - e, yr, zm]], N.rb);
      sk.face(1, roof, 'r', [[x0, h, z0], [x0 + e, yr, zm], [x0, h, z1]], N.rl);
      sk.face(1, roof, 'r', [[x1, h, z0], [x1, h, z1], [x1 - e, yr, zm]], N.rr);
    } else {
      sk.face(1, SLATE, 'u', [[x0, h, z0], [x1, h, z0], [x1, h, z1], [x0, h, z1]], N.u);
    }

    if (detail) {
      // A point on the front roof plane, `u` of the way up it.
      const onRoof = (x, u) => [x, h + u * rise, z0 + u * e];
      if (type === 'x' || type === 'hip') {
        for (let q = 0, count = w > 7 ? Math.floor(r() * 3) : 0; q < count; q++) {
          const xc = x0 + (w * (q + 1)) / (count + 1), [, yd, zd] = onRoof(xc, 0.3);
          sk.face(2, wall, 'w', [[xc - 1.2, yd, zd], [xc + 1.2, yd, zd], [xc + 1.2, yd + 1.7, zd], [xc, yd + 2.5, zd], [xc - 1.2, yd + 1.7, zd]], N.f);
          sk.face(2, roof, 'r', [[xc - 1.4, yd + 1.6, zd - 0.15], [xc, yd + 2.6, zd - 0.15], [xc, yd + 2.6, zd + 1.4], [xc - 1.4, yd + 1.6, zd + 1.4]], N.rl);
          sk.face(2, roof, 'r', [[xc, yd + 2.6, zd - 0.15], [xc + 1.4, yd + 1.6, zd - 0.15], [xc + 1.4, yd + 1.6, zd + 1.4], [xc, yd + 2.6, zd + 1.4]], N.rr);
          sk.window([[xc - 0.5, yd + 0.35, zd], [xc + 0.5, yd + 0.35, zd], [xc + 0.5, yd + 1.35, zd], [xc - 0.5, yd + 1.35, zd]], N.f, anySlot());
        }
        for (let q = 0, count = Math.floor(r() * 2.2); q < count; q++) {
          const xs = lerp(x0 + 0.8, x1 - 2, r());
          sk.window([onRoof(xs, 0.5), onRoof(xs + 1.2, 0.5), onRoof(xs + 1.2, 0.68), onRoof(xs, 0.68)], N.rf, r() < 0.4 ? anySlot() : -1);
        }
      }
      const roofY = (x, z) => {
        const along = h + rise * (1 - Math.abs(z - zm) / e), across = h + rise * (1 - Math.abs(x - xm) / (w / 2));
        if (type === 'x') return along;
        if (type === 'z') return across;
        if (type === 'hip') return Math.min(along, h + rise * Math.min(1, (x - x0) / e, (x1 - x) / e));
        return h;
      };
      for (let q = 0, count = Math.floor(r() * 2.5); q < count; q++) {
        const cx = lerp(x0 + 1.2, x1 - 1.2, r()), cz = type === 'z' ? z0 + d * (0.3 + 0.4 * r()) : zm - 0.8;
        const base = roofY(cx, cz) - 0.2, top = Math.max(base + 1.6, yr + 0.9), a = cx - 0.45, c = cx + 0.45, n = cz - 0.45, f = cz + 0.45;
        sk.face(2, RENDER, 'w', [[a, base, n], [c, base, n], [c, top, n], [a, top, n]], N.f);
        sk.face(2, RENDER, 'w', [[a, base, n], [a, base, f], [a, top, f], [a, top, n]], N.l);
        sk.face(2, RENDER, 'w', [[c, base, n], [c, top, n], [c, top, f], [c, base, f]], N.r);
        sk.face(2, RENDER, 'w', [[c, base, f], [c, top, f], [a, top, f], [a, base, f]], N.b);
      }
    }
    if (windows) {
      // Rows of windows along a wall from local ground corner a to b.
      const { glass, gap } = windows;
      const row = ([ax, az], [bx, bz], n) => {
        const len = Math.hypot(bx - ax, bz - az), cols = Math.max(1, Math.floor((len - 1) / gap)), half = 0.55 / len;
        const at = (v, yy) => [ax + (bx - ax) * v, yy, az + (bz - az) * v];
        for (let f = 0; f < floors; f++) {
          const y = 1.3 + f * 3.3;
          // Windows go by rooms of one to three, each room on its own schedule.
          for (let c = 0, left = 0, slot = 0; c < cols; c++, left--) {
            if (left <= 0) {
              left = 1 + Math.floor(r() * 3);
              slot = anySlot();
            }
            const u = (c + 0.5) / cols;
            sk.window([at(u - half, y), at(u + half, y), at(u + half, y + 1.7), at(u - half, y + 1.7)], n, slot, glass);
          }
        }
      };
      row([x0, z0], [x1, z0], N.f);
      row([x1, z1], [x0, z1], N.b);
      row([x0, z1], [x0, z0], N.l);
      row([x1, z0], [x1, z1], N.r);
      if (frontGable) {
        const y = h + rise * 0.25;
        sk.window([[xm - 0.45, y, z0], [xm + 0.45, y, z0], [xm + 0.45, y + 1.2, z0], [xm - 0.45, y + 1.2, z0]], N.f, anySlot(), glass);
      }
    }
  }

  // ---- Landmarks ----
  // Each landmark is a list of parts, each drawn as its own piece so the
  // town's depth sort sets them in order: { x, z } where it stands (for the
  // sort), `radius` keeping houses off its site, and `draw(sk, cam)` adding
  // its faces in its own frame. A part may carry `extras(cam, parent, id)`,
  // adding live elements after it (`id` names any gradient they need) and
  // returning their render.

  // Pyramid roof over the local box x0–x1, z0–z1 at height h, peaking `tall` above.
  const pyramid = (sk, paint, [x0, x1, z0, z1], h, tall) => {
    const apex = [(x0 + x1) / 2, h + tall, (z0 + z1) / 2], slope = Math.atan2(tall, (x1 - x0) / 2);
    const s = Math.sin(slope), c = Math.cos(slope);
    sk.face(1, paint, 'r', [[x0, h, z0], [x1, h, z0], apex], [0, c, -s]);
    sk.face(1, paint, 'r', [[x1, h, z1], [x0, h, z1], apex], [0, c, s]);
    sk.face(1, paint, 'r', [[x0, h, z0], apex, [x0, h, z1]], [-s, c, 0]);
    sk.face(1, paint, 'r', [[x1, h, z0], [x1, h, z1], apex], [s, c, 0]);
  };
  // A plain box's walls, floodlit from below at night like every public
  // building's.
  const box = (sk, paint, [x0, x1, z0, z1], h) => {
    [[[[x0, 0, z0], [x0, 0, z1], [x0, h, z1], [x0, h, z0]], N.l], [[[x1, 0, z0], [x1, h, z0], [x1, h, z1], [x1, 0, z1]], N.r],
     [[[x0, 0, z0], [x1, 0, z0], [x1, h, z0], [x0, h, z0]], N.f], [[[x1, 0, z1], [x0, 0, z1], [x0, h, z1], [x1, h, z1]], N.b]].forEach(([wall, n]) => {
      sk.face(0, paint, 'w', wall, n);
      sk.glow(wall, n, 'fl');
    });
  };
  const pane = (x0, x1, y0, y1, z) => [[x0, y0, z], [x1, y0, z], [x1, y1, z], [x0, y1, z]];

  // Gothic church, turned a little off the street: a long steep-roofed nave
  // with tall lancet windows down its sides, and in front a stone tower with
  // belfry openings, corner pinnacles and a tall tiled spire.
  const church = (x, z, angle) => {
    const T = frame(x, z, angle), at = (lx, lz) => T.point([lx, 0, lz]);
    const [nx, , nz] = at(0, 30), [tx, , tz] = at(0, 0);
    return [
      { x: nx, z: nz, radius: 30, T, draw(sk) {
        const h = 21, rise = 9 * Math.tan((55 * Math.PI) / 180), slope = Math.atan2(rise, 9);
        const s = Math.sin(slope), c = Math.cos(slope);
        box(sk, STONE, [-9, 9, 6, 54], h);
        sk.face(0, STONE, 'w', [[-9, h, 6], [9, h, 6], [0, h + rise, 6]], N.f);
        sk.face(1, TILE2, 'r', [[-9, h, 6], [0, h + rise, 6], [0, h + rise, 54], [-9, h, 54]], [-s, c, 0]);
        sk.face(1, TILE2, 'r', [[0, h + rise, 6], [9, h, 6], [9, h, 54], [0, h + rise, 54]], [s, c, 0]);
        for (let lz = 12; lz < 50; lz += 7) {
          sk.window([[-9, 5, lz + 2.4], [-9, 5, lz], [-9, 15, lz], [-9, 15, lz + 2.4]], N.l, PUBLIC);
          sk.window([[9, 5, lz], [9, 5, lz + 2.4], [9, 15, lz + 2.4], [9, 15, lz]], N.r, PUBLIC);
        }
      } },
      { x: tx, z: tz, radius: 10, T, draw(sk) {
        const body = [-6.5, 6.5, -4, 9], h = 52;
        box(sk, STONE, body, h);
        for (const cx of [-2.6, 2.6]) sk.window(pane(cx - 0.9, cx + 0.9, 42, 48, -4), N.f, PUBLIC);
        sk.window(pane(-1.4, 1.4, 24, 31, -4), N.f, PUBLIC);
        pyramid(sk, TILE, body, h, 36);
        for (const cx of [-5.7, 5.7]) pyramid(sk, TILE, [cx - 0.8, cx + 0.8, -4, -2.4], h, 7);
      } },
    ];
  };

  // Clock tower, square to the view: a stone tower with belfry openings
  // under a clock whose hands show the scene's time, its face softly lit on
  // the public buildings' schedule, capped by a copper pyramid.
  const clockTower = (x, z) => {
    const T = frame(x, z, 0);
    return [{
      x, z: z + 5, radius: 8, T,
      draw(sk) {
        box(sk, STONE, [-5, 5, 0, 10], 40);
        for (const cx of [-2.2, 2.2]) sk.window(pane(cx - 0.8, cx + 0.8, 27, 31.5, 0), N.f, PUBLIC);
        pyramid(sk, COPPER, [-5, 5, 0, 10], 40, 15);
      },
      extras(cam, parent, id) {
        const [cx, cy] = cam.at([x, 35, z]), r = 2.3 * cam.scale(z), band = bandOf(z);
        // When lit, the dial glows from its rim, fading toward its middle.
        const glow = el('radialGradient', { id }, parent);
        const stops = [el('stop', { offset: 0 }, glow), el('stop', { offset: 1 }, glow)];
        const face = el('circle', { cx: f1(cx), cy: f1(cy), r: f1(r), fill: `url(#${id})` }, parent);
        const ring = el('circle', { cx: f1(cx), cy: f1(cy), r: f1(r), fill: 'none', 'stroke-width': f1(r * 0.08) }, parent);
        const hand = (len, width) => el('line', { x1: f1(cx), y1: f1(cy), x2: f1(cx), y2: f1(cy - len), 'stroke-width': f1(width), 'stroke-linecap': 'round' }, parent);
        const hours = hand(r * 0.55, r * 0.11), minutes = hand(r * 0.85, r * 0.07);
        return (p, h, bands) => {
          const { d, y } = bands[band], lamp = litAt(h, SCHEDULES[PUBLIC]) * clamp01(p.dim / 0.6);
          // Ring and hands are drawn only partway from the face toward dark
          // iron, so the clock reads softly against the stone.
          const dial = mix(hazed(p, shaded(p, '#f2ead6', 0.7), d, y), '#e8c890', lamp * 0.35);
          stops[0].setAttribute('stop-color', dial);
          stops[1].setAttribute('stop-color', mix(dial, '#fff0c8', lamp * 0.35));
          ring.setAttribute('stroke', mix(dial, hazed(p, shaded(p, PAINTS[STONE], 0.4), d, y), 0.55));
          const ink = mix(dial, '#2a241e', 0.32);
          setAttrs(hours, { stroke: ink, transform: `rotate(${(((h % 12) / 12) * 360).toFixed(2)} ${f1(cx)} ${f1(cy)})` });
          setAttrs(minutes, { stroke: ink, transform: `rotate(${((h % 1) * 360).toFixed(2)} ${f1(cx)} ${f1(cy)})` });
        };
      },
    }];
  };

  // Baroque dome: a stone drum with tall windows under a copper dome and a
  // small lantern. The dome is drawn as two flat quarter-ovals on screen,
  // its left- and right-facing halves.
  const dome = (x, z) => {
    const T = frame(x, z, 0);
    return [{
      x, z: z + 7, radius: 11, T,
      draw(sk, cam) {
        box(sk, STONE, [-7, 7, 0, 14], 30);
        for (const cx of [-4, 0, 4]) sk.window(pane(cx - 0.8, cx + 0.8, 18, 25, 0), N.f, PUBLIC);
        const [cx, cy] = cam.at([x, 30, z + 7]), rx = 7.4 * cam.scale(z + 7), ry = rx * 0.95;
        const quarter = dir => [[cx, cy], ...Array.from({ length: 13 }, (_, i) => {
          const a = (i / 12) * (Math.PI / 2);
          return [cx + dir * Math.sin(a) * rx, cy - Math.cos(a) * ry];
        })];
        sk.flat(2, COPPER, 'r', BINS * 0.75, quarter(-1));
        sk.flat(2, COPPER, 'r', BINS * 0.25, quarter(1));
        const lw = rx * 0.14, top = cy - ry;
        sk.flat(2, STONE, 'w', 0, [[cx - lw, top + 1], [cx + lw, top + 1], [cx + lw, top - ry * 0.3], [cx - lw, top - ry * 0.3]]);
        sk.flat(2, COPPER, 'r', 0, [[cx - lw * 1.4, top - ry * 0.28], [cx + lw * 1.4, top - ry * 0.28], [cx, top - ry * 0.6]]);
      },
    }];
  };

  // ---- The town ----
  // Rows of blocks across the view. Each block is a short terrace turned its
  // own way (up to about ±26°), each house in it turned a little more, and a
  // house that would overlap a nearer block is left out. Farther rows spread
  // out (wider houses, deeper blocks, wider streets) so the far city stays a
  // manageable number of faces. Within NEAR meters every piece is sorted by
  // distance and drawn far to near, so houses at odd angles hide each other
  // correctly; beyond, each row is drawn as one batch by class, where a slip
  // in order is too small to see. Houses drop their roof details past DETAIL
  // meters and their dark window glass past GLASS_TO; farther off their
  // windows only show once lit, spaced out with the row's spread so each
  // house keeps about as many lights as a near one, all the way to the
  // horizon.
  const NEAR = 360, DETAIL = 220, GLASS_TO = 240;
  // The church and clock tower keep their places on a wide screen; in a
  // narrow strip, where those places would fall off the edge, each slides
  // in to stay within `inset` of the width from its side (see `within`).
  const landmarks = ({ W, n }) => {
    const within = (x, z, inset) => {
      const sx = W / 2 + (F * x) / z, kept = Math.min(Math.max(sx, W * inset), W * (1 - inset));
      return ((kept - W / 2) * z) / F;
    };
    return [
      ...church(within(lerp(-30, -120, n), 250, 0.12), 250, 0.18),
      ...clockTower(within(lerp(20, 80, n), 200, 0.12), 200),
      ...dome(150, 520),
      ...dome(-300, 800),
    ];
  };
  function town() {
    let layout, style, pre, used, bands, clocks, ground, washId, floodId, airGlow;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, horizon } = layout, cam = camera(layout);
        pre = ctx.id('');
        used = new Set();
        clocks = [];
        style = el('style', {}, ctx.layer);
        bands = Array.from({ length: BANDS }, (_, b) => ({ d: (b + 0.5) / BANDS, y: cam.at([0, 0, bandZ(b)])[1] }));
        const grad = el('linearGradient', { id: ctx.id('ground'), x1: 0, y1: 0, x2: 0, y2: 1 }, ctx.defs);
        ground = [el('stop', { offset: 0 }, grad), el('stop', { offset: 1 }, grad)];
        // The street glow fades up each lit wall: bright at the street, gone by
        // the top of the overlay (bounding-box units, so it fits any wall).
        const wash = el('linearGradient', { id: ctx.id('street'), x1: 0, y1: 1, x2: 0, y2: 0 }, ctx.defs);
        [[0, 1], [0.45, 0.6], [1, 0]].forEach(([offset, o]) => el('stop', { offset, 'stop-color': STREET_LIGHT, 'stop-opacity': o }, wash));
        washId = ctx.id('street');
        // Floodlights wash a public building's walls from their foot, lighting
        // them all the way up but brightest low down.
        const flood = el('linearGradient', { id: ctx.id('flood'), x1: 0, y1: 1, x2: 0, y2: 0 }, ctx.defs);
        [[0, 1], [0.5, 0.55], [1, 0.2]].forEach(([offset, o]) => el('stop', { offset, 'stop-color': FLOOD_LIGHT, 'stop-opacity': o }, flood));
        floodId = ctx.id('flood');
        // The core's light caught in the air above it at night: a low warm
        // haze over the rooftops, behind every building.
        const air = el('radialGradient', { id: ctx.id('air') }, ctx.defs);
        [[0, 0.9], [0.5, 0.35], [1, 0]].forEach(([offset, o]) => el('stop', { offset, 'stop-color': STREET_LIGHT, 'stop-opacity': o }, air));
        const [coreX] = cam.at([CORE[0], 0, CORE[1]]);
        airGlow = el('ellipse', { cx: f1(coreX), cy: f1(horizon), rx: f1(Math.max(W * 0.45, 300)), ry: 110, fill: `url(#${ctx.id('air')})` }, ctx.layer);
        el('rect', { y: f1(horizon), width: W, height: H - horizon, fill: `url(#${ctx.id('ground')})` }, ctx.layer);

        const marks = landmarks(layout);
        const near = [...marks];                       // pieces to depth-sort: { x, z, faces, extras }
        marks.forEach(m => {
          const sk = sketch(cam, m.T, bandOf(m.z));
          m.draw(sk, cam);
          m.faces = sk.faces;
        });
        const far = [];                                // rows beyond NEAR, far to near: [faces]
        // Placed houses as circles, by row, to keep blocks from overlapping.
        const placed = [];
        const clear = (x, z, radius, row, block) => !marks.some(m => Math.hypot(m.x - x, m.z - z) < m.radius + radius)
          && [row - 1, row, row + 1].every(i => !placed[i] || placed[i].every(o => o.block === block || Math.hypot(o.x - x, o.z - z) > (o.radius + radius) * 0.8));

        for (let i = 0, z = Z_NEAR; z < Z_FAR; i++) {
          const rr = rng(9100 + i * 7919);
          rr(); rr();
          const g = Math.max(1, z / 250), depth = lerp(10, 15, rr()) * g, period = 58 * g, off = rr() * period;
          const street = lerp(9, 16, rr()) * g, zc = z + depth / 2, reach = cam.reach(z + depth) + 20 * g;
          placed[i] = [];
          const rowFaces = [];
          const ks = [];
          for (let k = Math.floor((-reach - off) / period); k <= Math.floor((reach - off) / period); k++) ks.push(k);
          ks.sort((a, b) => Math.abs(a) - Math.abs(b));   // center out, so edge blocks never displace central ones
          for (const k of ks) {
            const br = rng(1 + ((i * 100003 + (k + 10000) * 1009) % 2147483000));
            br(); br();
            const angle = (br() - 0.5) * 0.9, bx = off + (k + 0.5) * period + (br() - 0.5) * 6 * g, bz = zc + (br() - 0.5) * 6 * g;
            const blockT = frame(bx, bz, angle), length = period - lerp(6, 11, br()) * g;
            for (let j = 0, u = -length / 2; length / 2 - u > 1; j++) {
              const r = rng(1 + ((i * 100003 + (k + 10000) * 1009 + (j + 1) * 31) % 2147483000));
              r(); r();
              let w = lerp(8, 15, r()) * g;
              if (length / 2 - u - w < 7 * g) w = length / 2 - u;
              const [hx, , hz] = blockT.point([u + w / 2, 0, 0]), d = depth * lerp(0.8, 1.1, r()), radius = Math.hypot(w, d) / 2;
              u += w;
              if (Math.abs(hx) - radius > cam.reach(hz) || !clear(hx, hz, radius, i, k)) continue;
              placed[i].push({ x: hx, z: hz, radius, block: k });
              const sk = sketch(cam, frame(hx, hz, angle + (r() - 0.5) * 0.14), bandOf(hz));
              building(sk, [-w / 2, w / 2, -d / 2, d / 2], r, { detail: hz < DETAIL, windows: hz < GLASS_TO ? { glass: true, gap: 2.5 } : { glass: false, gap: 3.5 * g }, lit: { level: coreLevel(hx, hz) } });
              if (hz < NEAR) near.push({ x: hx, z: hz, faces: sk.faces });
              else rowFaces.push(...sk.faces);
            }
          }
          if (rowFaces.length) far.push(rowFaces);
          z += depth + street;
        }

        const paint = painter(ctx.layer, pre, used);
        for (const faces of far.reverse()) {
          faces.sort(byStage).forEach(([, cls, pts]) => paint.draw(cls, pts));
        }
        near.sort((a, b) => Math.hypot(b.x, b.z) - Math.hypot(a.x, a.z));
        for (const piece of near) {
          piece.faces.sort(byStage).forEach(([, cls, pts]) => paint.draw(cls, pts));
          if (piece.extras) {
            paint.flush();
            clocks.push(piece.extras(cam, ctx.layer, ctx.id(`clock${clocks.length}`)));
          }
        }
        paint.flush();
      },
      render({ p, h, sun, moon }) {
        const side = lightSide({ sun, moon }, layout.W);
        const lift = sun.up ? 0.4 + 0.6 * sun.alt : 0.4, len = Math.hypot(side * 1.3, lift, 0.5);
        const L = [(side * 1.3) / len, lift / len, -0.5 / len];
        // One style sheet colors every face path by class, so a render sets a
        // few hundred rules instead of touching thousands of paths.
        const lit = new Map(), rules = [];
        for (const cls of used) {
          const m = cls.match(/^p(\d+)([wru])(\d+)b(\d)$/);
          if (!m) continue;
          const [, paint, kind, bin, band] = m, key = paint + kind + bin;
          if (!lit.has(key)) lit.set(key, shaded(p, PAINTS[paint], 0.28 + 0.72 * Math.max(0, dot(binNormal(kind, +bin), L))));
          const { d, y } = bands[band];
          rules.push(`.${pre}${cls}{fill:${hazed(p, lit.get(key), d, y)}}`);
        }
        const glass = mix(shaded(p, GLASS, 0.5), p.sky[2], 0.3 * (1 - p.dim));
        bands.forEach(({ d, y }, b) => rules.push(`.${pre}g${b}{fill:${hazed(p, glass, d, y)}}`));
        // Lit windows barely show against daylight and glow softly once it's dark.
        const glow = lerp(0.08, 0.6, clamp01(p.dim / 0.8));
        SCHEDULES.forEach((spans, s) => rules.push(`.${pre}s${s}{fill:${LAMPS[s % LAMPS.length]};opacity:${(litAt(h, spans) * glow).toFixed(3)}}`));
        // Street glow shows as the dusk deepens, and softer with distance.
        const dusk = clamp01((p.dim - 0.1) / 0.5);
        for (let g = 0; g < STREETS; g++) {
          const on = streetGlow(h, g) * dusk * 0.95;
          CORE_LIGHT.forEach((level, l) => bands.forEach(({ d }, b) =>
            rules.push(`.${pre}sg${g}${l}b${b}{fill:url(#${washId});opacity:${(on * level * (1 - 0.5 * d)).toFixed(3)}}`)));
        }
        // Public buildings stay floodlit through the night, on their own schedule.
        const flood = litAt(h, SCHEDULES[PUBLIC]) * dusk * 0.85;
        bands.forEach(({ d }, b) => rules.push(`.${pre}flb${b}{fill:url(#${floodId});opacity:${(flood * (1 - 0.4 * d)).toFixed(3)}}`));
        airGlow.setAttribute('opacity', (dusk * (streetGlow(h, 0) + streetGlow(h, 2)) * 0.17).toFixed(3));
        style.textContent = rules.join('');

        // The ground: a haze of far roofs at the horizon, streets below.
        ground[0].setAttribute('stop-color', hazed(p, shaded(p, mix(PAINTS[TILE], STREET, 0.5), 0.5), 1, layout.horizon));
        ground[1].setAttribute('stop-color', shaded(p, STREET, 0.4));
        for (const clock of clocks) clock(p, h, bands);
      },
    };
  }

  // ---- The balcony ----
  // The balcony the viewer stands on: a wrought-iron railing, black with a
  // deep green cast, right across the bottom of the view on a thin stone
  // ledge — handrail, bars, a band of rings and scrolls curling along its
  // foot — with a pot of geraniums at the left of the balcony floor and two
  // smaller planters at the right. It is the nearest thing and in the
  // viewer's own shadow, so it is the darkest layer, and nearly a silhouette
  // at night.
  const rect = (x, y, w, h) => [[x, y], [x + w, y], [x + w, y + h], [x, y + h]];
  const ellipse = (cx, cy, rx, ry, count = 20) => Array.from({ length: count }, (_, i) => {
    const a = (i / count) * Math.PI * 2;
    return [cx + Math.cos(a) * rx, cy + Math.sin(a) * ry];
  });
  // Pot paints (terracotta, glazed blue, cream) and bloom colors (red,
  // white, lavender, pink).
  const POTS = ['#a8583a', '#4a6a8a', '#d8ccb4'], BLOOMS = ['#c8303a', '#f0ece6', '#9a70c0', '#e07ab0'];
  // Wrought iron: black with a deep green cast.
  const IRON = '#1c3328';
  // A planter `size` wide standing on (x, base): a tapered pot, a round bowl
  // or a box, with a mound of leaves and, unless it is plain greenery, a
  // scatter of blooms. `shape`, `pot` and `bloom` (-1: none) are picked from
  // the seed unless given. Adds its pieces to `into` (pots and blooms by
  // paint, leaves).
  function planter(x, base, size, seed, into, { shape, pot, bloom } = {}) {
    const r = rng(seed);
    r(); r();
    shape ??= Math.floor(r() * 3);
    pot ??= Math.floor(r() * POTS.length);
    bloom ??= r() < 0.2 ? -1 : Math.floor(r() * BLOOMS.length);
    const w = size, k = size / 46;
    let top;
    if (shape === 0) {
      top = base - w * 0.87;
      into.pots[pot].push([[x - w / 2, top], [x + w / 2, top], [x + w * 0.38, base], [x - w * 0.38, base]]);
    } else if (shape === 1) {
      const hb = w * 0.55;
      top = base - hb;
      into.pots[pot].push(Array.from({ length: 13 }, (_, i) => {
        const a = (i / 12) * Math.PI;
        return [x + Math.cos(a) * w / 2, top + Math.sin(a) * hb];
      }));
    } else {
      top = base - w * 0.62;
      into.pots[pot].push(rect(x - w / 2, top, w, base - top));
    }
    for (let i = 0; i < 11; i++) into.leaves.push(ellipse(x + (r() - 0.5) * w * 1.4, top - r() * 26 * k, (9 + r() * 7) * k, (6 + r() * 4) * k, 12));
    // A fixed mound in the middle, so the scattered leaves never leave a gap there.
    into.leaves.push(ellipse(x, top - 8 * k, 14 * k, 9 * k, 12), ellipse(x - 6 * k, top - 17 * k, 10 * k, 7 * k, 12), ellipse(x + 6 * k, top - 19 * k, 10 * k, 7 * k, 12));
    if (bloom >= 0) {
      for (let i = 0; i < 9; i++) into.blooms[bloom].push(ellipse(x + (r() - 0.5) * w * 1.3, top - 9 * k - r() * 28 * k, (4 + r() * 3) * k, (4 + r() * 3) * k, 10));
    }
  }
  // A strip `w` wide along the polyline `pts`, as one outline.
  function strip(pts, w) {
    const left = [], right = [];
    pts.forEach(([x, y], i) => {
      const [ax, ay] = pts[Math.max(0, i - 1)], [bx, by] = pts[Math.min(pts.length - 1, i + 1)];
      const len = Math.hypot(bx - ax, by - ay) || 1, nx = (-(by - ay) / len) * (w / 2), ny = ((bx - ax) / len) * (w / 2);
      left.push([x + nx, y + ny]);
      right.push([x - nx, y - ny]);
    });
    return [...left, ...right.reverse()];
  }
  // A scroll: a spiral winding `turns` times inward from radius r0 around
  // (cx, cy), starting at angle `from`, clockwise for dir 1.
  const scroll = (cx, cy, r0, from, dir, turns, w) => strip(Array.from({ length: 29 }, (_, i) => {
    const t = i / 28, a = from + dir * t * turns * 2 * Math.PI, r = r0 * (1 - 0.7 * t);
    return [cx + Math.cos(a) * r, cy + Math.sin(a) * r];
  }), w);
  function balcony() {
    let parts;
    return {
      build(ctx) {
        const { W, H, n } = ctx.layout, s = lerp(0.75, 1, n);
        const top = H - 184 * s, floorY = H - 20 * s, foot = floorY - 12 * s;
        const iron = [], rings = [];
        // Handrail with its flat cap, the foot rail, and the two thin rails
        // framing the band of rings.
        const bandTop = top + 22 * s, bandBottom = top + 52 * s;
        iron.push(rect(-10, top - 3 * s, W + 20, 9 * s), rect(-10, foot, W + 20, 6 * s),
                  rect(-10, bandTop, W + 20, 3 * s), rect(-10, bandBottom, W + 20, 3 * s));
        // Bars, and a ring between each pair across the band.
        const gap = 22 * s, bar = 3 * s;
        for (let i = 0, x = 11 * s; x < W + gap; i++, x += gap) {
          iron.push(rect(x - bar / 2, top, bar, foot - top));
          const rx = gap / 2 - 1.5 * s, ry = (bandBottom - bandTop) / 2 - 1.5 * s, cy = (bandTop + bandBottom + 3 * s) / 2, cx = x + gap / 2;
          rings.push(ellipse(cx, cy, rx, ry, 18), ellipse(cx, cy, rx - 2.2 * s, ry - 2.2 * s, 18));
          // Every other bay, a pair of scrolls curling toward each other over the foot rail.
          if (i % 2 === 0) {
            const r0 = gap * 0.42, cyS = foot - r0 - 1 * s;
            iron.push(scroll(x + r0 + 0.5 * s, cyS, r0, Math.PI, 1, 1.1, 2.4 * s), scroll(x + 2 * gap - r0 - 0.5 * s, cyS, r0, 0, -1, 1.1, 2.4 * s));
          }
        }
        // Planters on the balcony floor: the geraniums near the left end, two
        // smaller ones of their own kinds near the right.
        const into = { pots: POTS.map(() => []), leaves: [], blooms: BLOOMS.map(() => []) };
        // In a narrow strip the geraniums slide out toward the left edge,
        // partly off it, to keep clear of the planters on the right.
        planter(Math.min(lerp(80, 160, n) * s, W * 0.16), floorY, 46 * s, 611, into, { shape: 0, pot: 0, bloom: 0 });
        // The right pair likewise hugs the right edge and closes up in a narrow strip.
        const right = W - Math.min(lerp(70, 130, n) * s, W * 0.2);
        planter(right, floorY, 30 * s, 613, into);
        planter(right - Math.min(lerp(50, 64, n) * s, W * 0.2), floorY, 26 * s, 619, into);
        // [path, paint, how much light it catches]
        parts = [
          [el('path', { d: silhouette([rect(-10, floorY, W + 20, H - floorY + 10)]) }, ctx.layer), '#5a544c', 0.3],
          [el('path', { d: silhouette(iron) }, ctx.layer), IRON, 0.3],
          [el('path', { d: rings.map(subpath).join(''), 'fill-rule': 'evenodd' }, ctx.layer), IRON, 0.3],
          ...into.pots.map((list, i) => [el('path', { d: silhouette(list) }, ctx.layer), POTS[i], 0.35]),
          [el('path', { d: silhouette(into.leaves) }, ctx.layer), '#3e5a32', 0.3],
          ...into.blooms.map((list, i) => [el('path', { d: silhouette(list) }, ctx.layer), BLOOMS[i], 0.45]),
        ];
      },
      render({ p }) {
        // In the viewer's shadow: well below the town's own shade.
        for (const [path, paint, k] of parts) path.setAttribute('fill', mix(shaded(p, paint, k), '#000000', 0.45));
      },
    };
  }

  WP.registerScene('old-town', {
    title: 'Old Town',
    sky: { latitude: 50, clarity: 0.4 },   // clarity: city lights wash out the fainter stars
    palette: PALETTE,
    layout: ({ H, n }) => ({
      horizon: H * (2 / 3),        // a third of the view is town, the rest sky
      s: lerp(0.5, 1, n),          // clouds: smaller where a full one wouldn't fit
    }),
    components: () => [
      C.sky(),
      C.stars(),
      C.horizonGlow(),
      // High cirrus streaks, behind everything else in the sky.
      // Long tufts reaching into view from beyond both side edges, their
      // heads out of sight; those from the right trail left (turned half
      // round, so their curl reads the other way).
      C.cirrus({ tufts: [
        { x: -0.06, above: 440, length: 520, angle: -10,  curl: 0.1,   fan: 0.3,  strands: 70, seed: 301, opacity: 0.5 },
        { x: -0.04, above: 360, length: 420, angle: -4,   curl: -0.05, fan: 0.25, strands: 60, seed: 303, opacity: 0.45 },
        { x: -0.08, above: 500, length: 460, angle: -18,  curl: 0.18,  fan: 0.4,  strands: 55, seed: 307, opacity: 0.4 },
        { x: 1.06,  above: 470, length: 540, angle: 188,  curl: -0.12, fan: 0.3,  strands: 70, seed: 309, opacity: 0.5 },
        { x: 1.04,  above: 390, length: 400, angle: 184,  curl: 0.06,  fan: 0.3,  strands: 55, seed: 311, opacity: 0.45 },
        { x: 1.08,  above: 320, length: 360, angle: 181,  curl: -0.04, fan: 0.25, strands: 45, seed: 313, opacity: 0.4 },
      ] }),
      C.meteors({ times: [22.4, 0.8, 3.3] }),
      C.contrails({ times: [8.2, 11.4, 14.9, 17.3] }),
      // Partly cloudy: big banks low over the horizon, and higher up clouds
      // growing as they climb the sky toward the viewer, the highest nearly
      // overhead and seen from underneath.
      C.clouds({ clouds: [
        { phase: 0.02, laps: 1, above: 80,  size: 1.6,  seed: 33,  opacity: 0.85 },
        { phase: 0.31, laps: 1, above: 120, size: 1.4,  seed: 47,  opacity: 0.85 },
        { phase: 0.64, laps: 1, above: 60,  size: 1.5,  seed: 58,  opacity: 0.8 },
      ] }),
      C.overheadClouds({ clouds: [
        { phase: 0.12, laps: 2, above: 200, size: 1.9,  seed: 61 },
        { phase: 0.47, laps: 2, above: 180, size: 1.8,  seed: 72 },
        { phase: 0.83, laps: 2, above: 250, size: 2.0,  seed: 84 },
        { phase: 0.22, laps: 3, above: 320, size: 2.25, seed: 95 },
        { phase: 0.58, laps: 3, above: 360, size: 2.3,  seed: 103 },
        { phase: 0.91, laps: 3, above: 300, size: 2.15, seed: 117 },
        { phase: 0.39, laps: 2, above: 430, size: 2.5,  seed: 129 },
        { phase: 0.74, laps: 1, above: 470, size: 2.55, seed: 131 },
        { phase: 0.05, laps: 2, above: 520, size: 2.65, seed: 143 },
        { phase: 0.52, laps: 3, above: 560, size: 2.75, seed: 157 },
      ] }),
      // Low banks toward the horizon in rows that sink, shrink, crowd
      // together and drift slower with distance, like a cloud deck seen in
      // perspective: the top row a little smaller than the big clouds about
      // 100 units up, each row below smaller still; the lowest are half
      // hidden behind the rooftops.
      C.clouds({ clouds: [
        { phase: 0.00, laps: 2, above: 87, size: 1.28, seed: 161, opacity: 0.85 },
        { phase: 0.46, laps: 2, above: 91, size: 1.36, seed: 167, opacity: 0.85 },
        { phase: 0.91, laps: 2, above: 88, size: 1.06, seed: 173, opacity: 0.85 },
        { phase: 0.28, laps: 2, above: 64, size: 0.87, seed: 179, opacity: 0.76 },
        { phase: 0.62, laps: 2, above: 61, size: 0.93, seed: 185, opacity: 0.76 },
        { phase: 0.96, laps: 2, above: 65, size: 0.98, seed: 191, opacity: 0.76 },
        { phase: 0.30, laps: 2, above: 62, size: 1.04, seed: 197, opacity: 0.76 },
        { phase: 0.52, laps: 1, above: 37, size: 0.60, seed: 203, opacity: 0.68 },
        { phase: 0.79, laps: 1, above: 41, size: 0.64, seed: 209, opacity: 0.68 },
        { phase: 0.07, laps: 1, above: 38, size: 0.69, seed: 215, opacity: 0.68 },
        { phase: 0.34, laps: 1, above: 42, size: 0.72, seed: 221, opacity: 0.68 },
        { phase: 0.61, laps: 1, above: 39, size: 0.77, seed: 227, opacity: 0.68 },
        { phase: 0.74, laps: 1, above: 27, size: 0.42, seed: 233, opacity: 0.63 },
        { phase: 0.97, laps: 1, above: 24, size: 0.45, seed: 239, opacity: 0.63 },
        { phase: 0.20, laps: 1, above: 21, size: 0.48, seed: 245, opacity: 0.63 },
        { phase: 0.43, laps: 1, above: 25, size: 0.51, seed: 251, opacity: 0.63 },
        { phase: 0.65, laps: 1, above: 22, size: 0.54, seed: 257, opacity: 0.63 },
        { phase: 0.88, laps: 1, above: 26, size: 0.42, seed: 263, opacity: 0.63 },
        { phase: 0.95, laps: 1, above: 11, size: 0.28, seed: 269, opacity: 0.59 },
        { phase: 0.15, laps: 1, above: 15, size: 0.30, seed: 275, opacity: 0.59 },
        { phase: 0.34, laps: 1, above: 12, size: 0.32, seed: 281, opacity: 0.59 },
        { phase: 0.54, laps: 1, above: 9, size: 0.33, seed: 287, opacity: 0.59 },
        { phase: 0.73, laps: 1, above: 13, size: 0.26, seed: 293, opacity: 0.59 },
        { phase: 0.93, laps: 1, above: 10, size: 0.28, seed: 299, opacity: 0.59 },
        { phase: 0.13, laps: 1, above: 14, size: 0.30, seed: 305, opacity: 0.59 },
      ] }),
      town(),
      balcony(),
    ],
  });
})();
