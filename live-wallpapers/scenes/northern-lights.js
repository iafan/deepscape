// A cabin in a forest clearing far in the north, in deep snow, under a clear
// sky. Snow-laden spruces ring the clearing and run off toward snowy peaks,
// and in the middle stands a falu-red wooden house with white trim and a
// thick blanket of snow on its roof; smoke from its chimney rises and drifts
// with the wind all day and night. The house, its shadow on the snow and the
// forest are real 3D (see Old Town), painted as flat planes of color that
// catch the low winter light by the way they face. At dusk the windows light
// up room by room, spilling warm light onto the snow, and the porch lantern
// burns until dawn. The night sky is clear: the Milky Way, crowds of
// stars wheeling around the pole star, and through the night an aurora that
// builds, peaks around midnight and fades, tinting the snow green.
//
// The view looks north, so the stars wheel around the pole above the top of
// the view; the light, as in every scene, comes from the left at dawn and
// the right at dusk. Trees are seeded by their place on the ground, so a
// resize only shows more or less of the same forest.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, lerp, smooth, clamp01, rng, mix, fbm, noise1D, silhouette, lightSide, dot3: dot, camera, frame, distanceBands, shade, hazeToSky, painter, byStage, litAt } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors): sky top/mid/horizon; glow: horizon
  // glow with glowA strength; light: the color the daylight tints every
  // painted surface, by lightA; dim: how far surfaces sink toward night blue
  // as the light goes; stars: night visibility. A far-northern winter day
  // is short — dark until about 8 am, the sun up from 8:36 to 15:24 (see
  // the scene's `sun`), dark again by about 4 pm — and its low sun keeps
  // pastel warmth near the horizon all day.
  const PALETTE = [
    { h: 0,    sky: ['#03060f', '#070f24', '#0f1c36'], glow: '#2a3a6a', glowA: 0,    light: '#8aa2d6', lightA: 0.25, dim: 0.78, stars: 1   },
    { h: 6.2,  sky: ['#040812', '#0a132c', '#16264a'], glow: '#3a4a86', glowA: 0.08, light: '#8aa2d6', lightA: 0.25, dim: 0.78, stars: 1   },
    { h: 7.4,  sky: ['#0e1840', '#2c3c74', '#76709e'], glow: '#c08ab8', glowA: 0.35, light: '#a0a4dc', lightA: 0.3,  dim: 0.58, stars: 0.35 },
    { h: 8.6,  sky: ['#2c4a8a', '#a0a2cc', '#ffcaa8'], glow: '#ffc890', glowA: 0.9,  light: '#ffc09a', lightA: 0.45, dim: 0.22, stars: 0   },
    { h: 10,   sky: ['#4682c6', '#9cc2e2', '#f2e2d8'], glow: '#ffecd4', glowA: 0.45, light: '#ffeedc', lightA: 0.3,  dim: 0.06, stars: 0   },
    { h: 12,   sky: ['#3c7cc6', '#88b6e0', '#dde9f2'], glow: '#ffffff', glowA: 0.25, light: '#ffffff', lightA: 0.1,  dim: 0,    stars: 0   },
    { h: 13.8, sky: ['#4680c4', '#9abce0', '#f4dcc6'], glow: '#ffdcb0', glowA: 0.5,  light: '#ffe2c4', lightA: 0.3,  dim: 0.04, stars: 0   },
    { h: 15.3, sky: ['#3e4e8c', '#c68ca4', '#ffbe92'], glow: '#ffb47c', glowA: 1,    light: '#ffa078', lightA: 0.45, dim: 0.2,  stars: 0   },
    { h: 16.1, sky: ['#141d4c', '#464884', '#ae809c'], glow: '#e08a9a', glowA: 0.5,  light: '#a094c4', lightA: 0.35, dim: 0.52, stars: 0.3 },
    { h: 17,   sky: ['#050a1e', '#0e1838', '#20305a'], glow: '#4a5a9a', glowA: 0.1,  light: '#8aa0d4', lightA: 0.25, dim: 0.74, stars: 0.85 },
    { h: 18.2, sky: ['#03060f', '#070f24', '#0f1c36'], glow: '#2a3a6a', glowA: 0,    light: '#8aa2d6', lightA: 0.25, dim: 0.78, stars: 1   },
  ];

  // Paints, before light, night and distance: snow, trodden snow, spruce
  // needles, rock, falu red boards and their darker seams, white trim, dark
  // wood (door, fascia), chimney stone, window glass.
  const PAINTS = ['#f4f7fb', '#d6dce6', '#1c3a2e', '#545a64', '#8e2e24', '#6e2019', '#eee8de', '#4a3426', '#8a8680', '#26303c'];
  const SNOW = 0, TRODDEN = 1, NEEDLES = 2, ROCK = 3, BOARDS = 4, SEAMS = 5, TRIM = 6, WOOD = 7, STONE = 8, GLASS = 9;
  // Paints that are snow, and so take the aurora's green at night.
  const SNOWY = new Set([SNOW, TRODDEN]);
  const AURORA_TINT = '#5cf0a8', LAMP = '#ffc47a', SMOKE = '#dfe3ea';
  // How far the farthest surfaces blend into the sky behind them by day.
  const FADE = 0.75;

  const f1 = v => v.toFixed(1);
  const unit = v => { const l = Math.hypot(...v); return v.map(c => c / l); };

  // A surface's color in this light (see `shade`), by paint index; snow
  // then takes the aurora's green by `glow`.
  const shaded = (p, paint, k, glow = 0) => {
    const c = shade(p, PAINTS[paint], k);
    return SNOWY.has(paint) && glow > 0.002 ? mix(c, AURORA_TINT, glow * 0.14) : c;
  };
  // A color blended toward the sky with distance (see `hazeToSky`).
  const hazed = (p, color, d, y) => hazeToSky(p, color, d, y, FADE);

  // Which way the light comes from, as a unit vector toward it (world axes,
  // see the camera): the sun's or moon's side, low in the sky as a winter
  // sun stays, and from behind the viewer, so the house's shadow falls away
  // across the snow.
  const lightDir = ({ sun, moon }, W) => unit([lightSide({ sun, moon }, W) * 1.3, sun.up ? 0.3 + 0.35 * sun.alt : 0.4, -0.5]);

  // ---- Tones ----
  // Every surface color is a tone: a paint, the way the surface faces (its
  // normal) and a haze ({ id, d, y }: distance and screen height). Paths
  // carry a tone's class, and one style sheet per component colors every
  // class, so a render sets a few dozen rules instead of touching thousands
  // of paths.
  function tones() {
    const list = [], index = new Map();
    return {
      cls(paint, n, haze) {
        const key = `${paint}|${n.map(v => v.toFixed(2))}|${haze.id}`;
        if (!index.has(key)) { index.set(key, list.length); list.push({ paint, n: unit(n), haze }); }
        return `t${index.get(key)}`;
      },
      rules(pre, p, L, glow) {
        return list.map(({ paint, n, haze: { d, y } }, i) =>
          `.${pre}t${i}{fill:${hazed(p, shaded(p, paint, 0.28 + 0.72 * Math.max(0, dot(n, L)), glow), d, y)}}`).join('');
      },
    };
  }
  // ---- Mountains ----
  // Snowy ranges beyond the forest, far to near. Each is a jagged skyline of
  // peaks, every peak split down a fall line from its summit into a left and
  // a right flank that catch the light from their own sides, with dark rock
  // gullies scoring both. Its foot sits just under the horizon, behind the
  // far forest; the aurora's glow tints the snow. Per range: `d` distance
  // for haze (0–1), `lift` how far its valleys sit above the horizon, `h`
  // peak height, `wl` spacing of peaks,
  // all in units, and its `seed`.
  const FLANK = [[-0.7, 0.55, -0.45], [0.7, 0.55, -0.45]];
  function mountains(ranges, aurora) {
    let style, pre, tone, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, horizon } = layout, foot = horizon + 8;
        pre = ctx.id('');
        tone = tones();
        style = el('style', {}, ctx.layer);
        const paint = painter(ctx.layer, pre);
        ranges.forEach((range, ri) => {
          const { d, lift, h, wl, seed } = range, haze = { id: `m${ri}`, d, y: horizon - lift - h * 0.5 };
          const crest = fbm(seed, 4), mass = fbm(seed + 3, 2), r = rng(seed * 7);
          const pts = [];
          for (let x = -12; x <= W + 12; x += 3) {
            const u = x - W / 2, ridged = 1 - Math.abs(2 * crest(u / wl) - 1);
            pts.push([x, horizon - lift - h * ridged ** 1.6 * (0.35 + 0.65 * mass(u / (wl * 3)))]);
          }
          // Summits: the highest point within about a third of a peak's
          // spacing either side, standing well clear of the valleys.
          const k = Math.max(3, Math.round(wl / 9));
          const peaks = pts.map((_, i) => i).filter(i => {
            for (let j = Math.max(0, i - k); j <= Math.min(pts.length - 1, i + k); j++) if (pts[j][1] < pts[i][1]) return false;
            return horizon - lift - pts[i][1] > h * 0.15;
          });
          const body = [[[-12, foot], ...pts, [W + 12, foot]]], right = [], gullies = [[], []];
          peaks.forEach((pi, n) => {
            const next = n + 1 < peaks.length ? peaks[n + 1] : pts.length - 1;
            let saddle = pi;
            for (let j = pi; j <= next; j++) if (pts[j][1] > pts[saddle][1]) saddle = j;
            const [px, py] = pts[pi], lean = (r() - 0.5) * 0.3 * (foot - py);
            const spine = Array.from({ length: 7 }, (_, s) => {
              const t = s / 6;
              return [px + lean * t + (s && s < 6 ? (r() - 0.5) * 6 : 0), lerp(py, foot, t)];
            });
            right.push([...pts.slice(pi, saddle + 1), [pts[saddle][0], foot], ...spine.slice().reverse()]);
            // Gullies: dark rock streaks running down the fall line from the
            // ridge, tapering to nothing, on either flank.
            for (let g = 0; g < 5; g++) {
              const side = g % 2, j = pi + (side ? 1 : -1) * (1 + Math.floor(r() * k * 0.8));
              if (j < 0 || j >= pts.length) continue;
              const [gx, gy] = pts[j], len = (foot - gy) * (0.2 + r() * 0.4), w = (1.5 + r() * 2.5) * (h / 200);
              const slant = (side ? 1 : -1) * (0.15 + r() * 0.3), line = Array.from({ length: 6 }, (_, s) => {
                const t = s / 5;
                return [gx + slant * len * t + (r() - 0.5) * 2, gy + len * t, w * (1 - t) ** 0.7];
              });
              gullies[side].push([...line.map(([x, y, hw]) => [x - hw, y]), ...line.reverse().map(([x, y, hw]) => [x + hw, y])]);
            }
          });
          body.forEach(poly => paint.draw(tone.cls(SNOW, FLANK[0], haze), poly));
          right.forEach(poly => paint.draw(tone.cls(SNOW, FLANK[1], haze), poly));
          gullies.forEach((list, side) => list.forEach(poly => paint.draw(tone.cls(ROCK, FLANK[side], haze), poly)));
        });
        paint.flush();
      },
      render({ p, h, sun, moon }) {
        style.textContent = tone.rules(pre, p, lightDir({ sun, moon }, layout.W), aurora.glow(h) * p.stars);
      },
    };
  }

  // ---- Camera ----
  // A camera EYE meters up at the edge of the clearing, with focal length F
  // (see `camera`).
  const F = 720, EYE = 7;

  // Distance bands, for haze: from the foot of the clearing to the far
  // forest (see `distanceBands`).
  const Z_NEAR = 5, Z_FAR = 700, BANDS = 8;
  const { of: bandOf, list: bandList } = distanceBands(Z_NEAR, Z_FAR, BANDS);

  // ---- Lights ----
  // The house's rooms keep their own hours: lit from dusk, off at bedtime,
  // the kitchen again early in the morning, and the porch lantern from dusk
  // until just before dawn (see `litAt`).
  const LIGHTS = {
    living:  [[15.6, 23.3]],
    kitchen: [[15.3, 21.8], [6.1, 8.9]],
    bedroom: [[20.9, 23.8], [6.6, 7.9]],
    attic:   [[17.2, 20.4], [22.6, 25.1]],
    porch:   [[15.5, 32.1]],
  };

  // ---- The cabin ----
  // A storey and a half under a steep gabled roof, its ridge along the
  // front: falu red board walls with darker seams, white corner boards and
  // window frames, a dark door with a lantern beside it, a stone chimney,
  // snow thick on the roof and its eaves, and snow banked against the walls.
  // Built in its own frame: x along the front (−X…X), z back (−Z…Z), y up.
  // `sk.face(stage, paint, pts, n)` adds a face; `sk.lamp(pts, n, room)` a
  // lit pane; `sk.pool(center, n, width, room)` the light a window spills
  // on the snow; `sk.halo(center, n, size, room)` a light's glow in the air.
  const X = 5, Z = 3.5, WALL = 3.4, PITCH = (40 * Math.PI) / 180, EAVE = 0.6, VERGE = 0.45, SNOW_T = 0.38, FASCIA = 0.22;
  const TAN = Math.tan(PITCH), EAVE_Y = WALL - EAVE * TAN, RIDGE_Y = WALL + Z * TAN;
  // Each wall as a local origin at its left end (seen from outside), the
  // direction along it, its outward normal, its length and whether it is a
  // gable end.
  const WALLS = [
    { o: [-X, -Z], u: [1, 0],  n: [0, -1], len: 2 * X, gable: false },
    { o: [X, -Z],  u: [0, 1],  n: [1, 0],  len: 2 * Z, gable: true },
    { o: [X, Z],   u: [-1, 0], n: [0, 1],  len: 2 * X, gable: false },
    { o: [-X, Z],  u: [0, -1], n: [-1, 0], len: 2 * Z, gable: true },
  ];
  // Windows per wall: [along, sill height, width, height, room]; the front
  // also has the door at DOOR along it.
  const WINDOWS = [
    [[1.4, 1.0, 1.1, 1.3, 'kitchen'], [6.2, 1.0, 1.1, 1.3, 'living'], [8.4, 1.0, 1.1, 1.3, 'living']],
    [[1.8, 1.0, 1.0, 1.3, 'living'], [5.2, 1.0, 1.0, 1.3, 'bedroom'], [3.5, 4.1, 0.8, 1.0, 'attic']],
    [[2.5, 1.0, 1.1, 1.3, 'bedroom'], [7.5, 1.0, 1.1, 1.3, 'kitchen']],
    [[1.8, 1.0, 1.0, 1.3, 'kitchen'], [5.2, 1.0, 1.0, 1.3, 'kitchen'], [3.5, 4.1, 0.8, 1.0, 'attic']],
  ];
  const DOOR = 3.6;
  // Where smoke leaves the chimney, in the house's frame.
  const CHIMNEY = [2.4, -0.4];
  const CHIMNEY_TOP = RIDGE_Y + 1.3;
  // Where the house stands in the world, [x, z] in meters, and how wide it
  // looks across, eaves included, turned as it stands.
  const HOUSE = [6.7, 47], HOUSE_SPAN = 13;

  function cabin(sk) {
    const up = [0, 1, 0];
    for (const [wi, wall] of WALLS.entries()) {
      const { o, u, n, len, gable } = wall, nn = [n[0], 0, n[1]];
      // A point `a` along the wall at height y, `out` meters in front of it.
      const at = (a, y, out = 0) => [o[0] + u[0] * a + n[0] * out, y, o[1] + u[1] * a + n[1] * out];
      const top = a => (gable ? WALL + (Z - Math.abs(a - Z)) * TAN : WALL);
      sk.face(0, BOARDS, gable ? [at(0, 0), at(len, 0), at(len, WALL), at(Z, RIDGE_Y), at(0, WALL)] : [at(0, 0), at(len, 0), at(len, WALL), at(0, WALL)], nn);
      // Board seams, and white boards at the corners.
      for (let a = 0.45; a < len - 0.3; a += 0.45) sk.face(0.5, SEAMS, [at(a - 0.03, 0, 0.01), at(a + 0.03, 0, 0.01), at(a + 0.03, top(a), 0.01), at(a - 0.03, top(a), 0.01)], nn);
      for (const [a0, a1] of [[0, 0.2], [len - 0.2, len]]) sk.face(0.6, TRIM, [at(a0, 0, 0.02), at(a1, 0, 0.02), at(a1, top(a1), 0.02), at(a0, top(a0), 0.02)], nn);
      // Windows: frame, glass, the lamp behind it, then the crossbars, so a
      // lit window still shows its panes.
      for (const [a, y, w, hgt, room] of WINDOWS[wi]) {
        const pane = (x0, x1, y0, y1, out) => [at(x0, y0, out), at(x1, y0, out), at(x1, y1, out), at(x0, y1, out)];
        sk.face(1, TRIM, pane(a - w / 2 - 0.12, a + w / 2 + 0.12, y - 0.14, y + hgt + 0.12, 0.03), nn);
        sk.face(2, GLASS, pane(a - w / 2, a + w / 2, y, y + hgt, 0.04), nn);
        sk.lamp(pane(a - w / 2, a + w / 2, y, y + hgt, 0.05), nn, room);
        sk.face(4, TRIM, pane(a - 0.04, a + 0.04, y, y + hgt, 0.06), nn);
        sk.face(4, TRIM, pane(a - w / 2, a + w / 2, y + hgt * 0.55 - 0.04, y + hgt * 0.55 + 0.04, 0.06), nn);
        sk.halo(at(a, y + hgt / 2, 0.3), nn, w * 1.6, room);
        if (y < 2) sk.pool(at(a, 0, 0.05), nn, w, room);
      }
      // Snow banked against the foot of the wall, cleared at the door.
      const banks = wi === 0 ? [[-0.3, DOOR - 0.9], [DOOR + 0.9, len + 0.3]] : [[-0.3, len + 0.3]];
      for (const [a0, a1] of banks) {
        sk.face(0.7, SNOW, [at(a0, 0.5, 0.05), at(a1, 0.5, 0.05), at(a1 + 0.4, 0, 0.9), at(a0 - 0.4, 0, 0.9)], [n[0] * 0.55, 0.83, n[1] * 0.55]);
      }
      if (wi === 0) {
        const door = (x0, x1, y1, out) => [at(x0, 0, out), at(x1, 0, out), at(x1, y1, out), at(x0, y1, out)];
        sk.face(1, TRIM, door(DOOR - 0.62, DOOR + 0.62, 2.28, 0.03), nn);
        sk.face(2, WOOD, door(DOOR - 0.5, DOOR + 0.5, 2.15, 0.04), nn);
        // The porch lantern beside the door: a small dark box with a lit glass.
        const lx = DOOR + 0.95;
        sk.face(2, WOOD, [at(lx - 0.14, 1.72, 0.06), at(lx + 0.14, 1.72, 0.06), at(lx + 0.14, 2.2, 0.06), at(lx - 0.14, 2.2, 0.06)], nn);
        sk.lamp([at(lx - 0.09, 1.78, 0.07), at(lx + 0.09, 1.78, 0.07), at(lx + 0.09, 2.12, 0.07), at(lx - 0.09, 2.12, 0.07)], nn, 'porch');
        sk.halo(at(lx, 1.95, 0.2), nn, 1.4, 'porch');
      }
    }

    // The roof: snow lying on both planes, its edge showing at the eaves
    // over a dark fascia board, and the same along the gable verges.
    const xg = X + VERGE, ze = Z + EAVE, lip = 0.1;
    for (const s of [-1, 1]) {
      const rn = [0, Math.cos(PITCH), s * Math.sin(PITCH)], en = [0, 0, s];
      sk.face(5, SNOW, [[-xg, EAVE_Y + SNOW_T, s * (ze + lip)], [xg, EAVE_Y + SNOW_T, s * (ze + lip)], [xg, RIDGE_Y + SNOW_T, 0], [-xg, RIDGE_Y + SNOW_T, 0]], rn);
      sk.face(5, WOOD, [[-xg, EAVE_Y - FASCIA, s * ze], [xg, EAVE_Y - FASCIA, s * ze], [xg, EAVE_Y, s * ze], [-xg, EAVE_Y, s * ze]], en);
      sk.face(5.5, SNOW, [[-xg, EAVE_Y, s * (ze + lip)], [xg, EAVE_Y, s * (ze + lip)], [xg, EAVE_Y + SNOW_T, s * (ze + lip)], [-xg, EAVE_Y + SNOW_T, s * (ze + lip)]], en);
      for (const v of [-1, 1]) {
        const x = v * (xg + 0.02), vn = [v, 0, 0];
        sk.face(5.5, WOOD, [[x, EAVE_Y - FASCIA, s * ze], [x, RIDGE_Y - FASCIA, 0], [x, RIDGE_Y, 0], [x, EAVE_Y, s * ze]], vn);
        sk.face(5.5, SNOW, [[x, EAVE_Y, s * (ze + lip)], [x, RIDGE_Y, 0], [x, RIDGE_Y + SNOW_T, 0], [x, EAVE_Y + SNOW_T, s * (ze + lip)]], vn);
      }
    }
    // Chimney: a stone stack rising out of the snow on the front roof plane,
    // just below the ridge, capped with snow. Drawn after the roof, so its
    // faces start at the snow's surface.
    const [cx, cz] = CHIMNEY, a = cx - 0.4, b = cx + 0.4, n0 = cz - 0.4, n1 = cz + 0.4, t = CHIMNEY_TOP;
    const onSnow = z => RIDGE_Y + SNOW_T - Math.abs(z) * TAN;
    sk.face(6, STONE, [[a, onSnow(n0), n0], [b, onSnow(n0), n0], [b, t, n0], [a, t, n0]], [0, 0, -1]);
    sk.face(6, STONE, [[a, onSnow(n1), n1], [a, onSnow(n0), n0], [a, t, n0], [a, t, n1]], [-1, 0, 0]);
    sk.face(6, STONE, [[b, onSnow(n0), n0], [b, onSnow(n1), n1], [b, t, n1], [b, t, n0]], [1, 0, 0]);
    const c0 = a - 0.08, c1 = b + 0.08, d0 = n0 - 0.08, d1 = n1 + 0.08, ct = t + 0.22;
    sk.face(6.5, SNOW, [[c0, t, d0], [c1, t, d0], [c1, ct, d0], [c0, ct, d0]], [0, 0, -1]);
    sk.face(6.5, SNOW, [[c0, t, d1], [c0, t, d0], [c0, ct, d0], [c0, ct, d1]], [-1, 0, 0]);
    sk.face(6.5, SNOW, [[c1, t, d0], [c1, t, d1], [c1, ct, d1], [c1, ct, d0]], [1, 0, 0]);
    sk.face(6.6, SNOW, [[c0, ct, d0], [c1, ct, d0], [c1, ct, d1], [c0, ct, d1]], up);
  }
  // The house's solid outline, for its shadow: footprint, eaves, ridge and
  // chimney top, in its frame.
  const OUTLINE = [
    [-X, 0, -Z], [X, 0, -Z], [X, 0, Z], [-X, 0, Z],
    [-X - VERGE, EAVE_Y, -Z - EAVE], [X + VERGE, EAVE_Y, -Z - EAVE], [X + VERGE, EAVE_Y, Z + EAVE], [-X - VERGE, EAVE_Y, Z + EAVE],
    [-X - VERGE, RIDGE_Y + SNOW_T, 0], [X + VERGE, RIDGE_Y + SNOW_T, 0], [CHIMNEY[0], CHIMNEY_TOP, CHIMNEY[1]],
  ];
  // Convex hull of 2D points (monotone chain).
  function hull(points) {
    const pts = points.slice().sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    const cross = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
    const half = list => list.reduce((h, p) => {
      while (h.length >= 2 && cross(h[h.length - 2], h[h.length - 1], p) <= 0) h.pop();
      h.push(p);
      return h;
    }, []);
    const lower = half(pts), upper = half(pts.slice().reverse());
    return [...lower.slice(0, -1), ...upper.slice(0, -1)];
  }

  // ---- Spruces ----
  // Snow-laden spruce as in the northern forest: narrow and spire-topped,
  // its short tiers of boughs drooping under caps of snow, at screen size
  // `h`. Split down the trunk so each half catches the light from its own
  // side: returns [body, snow] polygon lists per side, [left, right].
  function spruce(x, base, h, r) {
    const tiers = Math.max(3, Math.min(11, Math.round(h / 14))), trunkH = h * 0.05, crown = h - trunkH;
    const halfW = h * lerp(0.13, 0.19, r()), tw = Math.max(0.4, h * 0.012), droop = (crown / tiers) * 0.35;
    // Per tier: how far it reaches, and a shared jitter so both halves of a
    // tier sit at one height.
    const reach = Array.from({ length: tiers }, (_, k) => halfW * (1 - k / tiers) ** 0.9 * (0.8 + 0.4 * r()));
    const sides = [-1, 1].map(dir => {
      const tip = k => [x + dir * reach[k], base - trunkH - (k / tiers) * crown + droop];
      const notch = k => [x + dir * reach[k] * 0.28, base - trunkH - ((k + 0.8) / tiers) * crown];
      const body = [[x - dir * 0.3, base], [x + dir * tw, base], [x + dir * tw, base - trunkH]];
      const snow = [];
      let from = [x + dir * tw, base - trunkH - droop];
      for (let k = 0; k < tiers; k++) {
        const [tx, ty] = tip(k);
        body.push([tx, ty], notch(k));
        // The snow cap on this tier's top: a crescent lying along it from
        // the notch above the last tier out past its tip.
        const [ax, ay] = from, th = h * 0.028 * (1 - (k / tiers) * 0.5), cap = [], under = [];
        for (let s = 0; s <= 5; s++) {
          const u = s / 5, px = lerp(ax, tx + dir * th * 0.4, u), py = lerp(ay, ty, u), bump = Math.sin(Math.PI * Math.min(1, u * 1.08)) ** 0.6;
          cap.push([px, py - th * (0.3 + bump)]);
          under.push([px, py + th * 0.3 * Math.sin(Math.PI * u)]);
        }
        snow.push([...cap, ...under.reverse()]);
        from = notch(k);
      }
      body.push([x, base - h], [x - dir * 0.3, base - h * 0.9]);
      return [body, snow];
    });
    // A dollop of snow on the spire.
    const top = base - h, cap = h * 0.02;
    sides[0][1].push([[x - cap * 1.2, top + cap * 3], [x, top - cap * 0.5], [x, top + cap * 3.2]]);
    sides[1][1].push([[x, top - cap * 0.5], [x + cap * 1.2, top + cap * 3], [x, top + cap * 3.2]]);
    return sides;
  }
  const NEEDLE_N = [[-0.6, 0.25, -0.75], [0.6, 0.25, -0.75]], SNOWCAP_N = [[-0.35, 0.85, -0.4], [0.35, 0.85, -0.4]];

  // ---- The clearing ----
  // An open ellipse of snow around the house (CLEARING: center x, z and radii
  // in meters), ringed by spruce on its far side; everything nearer than its
  // middle stays open snow, so no tree stands between the viewer and the
  // house, even at the edges of a wide view. Beyond it the forest runs in
  // rows off to Z_FAR, rows and trees spreading out with distance so the far
  // forest stays a manageable number of shapes; within NEAR meters every
  // tree and the house are sorted by distance and drawn far to near, and
  // beyond, each row is drawn as one batch.
  const CLEARING = [3, 72, 40, 52], NEAR = 140;
  const inClearing = (x, z) => z < CLEARING[1] || ((x - CLEARING[0]) / CLEARING[2]) ** 2 + ((z - CLEARING[1]) / CLEARING[3]) ** 2 < 1;

  function woods(aurora) {
    let layout, cam, style, pre, tone, bands, T, houseBand, groundStops, shadow, puffs, puffStops, wind, wobble;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, n, horizon } = layout;
        // The camera: on a wide screen it stands at the origin with the house
        // at HOUSE; in a narrower one it backs away and steps toward the
        // house's side, so the house stays whole, nearer the middle, while
        // the world around it stays put and more of it comes into view. `n`
        // bottoms out at the narrowest proportions it tracks, so the camera
        // also backs off far enough that the house's HOUSE_SPAN meters fill
        // at most 65% of the width, and the house keeps shrinking in the
        // thinnest strips. `ahead` and `aside` are where the house stands
        // from the camera.
        const ahead = Math.max(lerp(67, 47, n), (F * HOUSE_SPAN) / (0.65 * W)), aside = lerp(1.3, 6.7, n);
        cam = camera(layout, { focal: F, eye: EYE, from: [HOUSE[0] - aside, HOUSE[1] - ahead] });
        const [cx, cz] = cam.from;
        // The haze band a world distance z falls in.
        const bandAt = z => bands[bandOf(cam.depth(z))];
        pre = ctx.id('');
        tone = tones();
        style = el('style', {}, ctx.layer);
        bands = bandList(cam);

        // Snow on the ground: the far forest floor at the horizon, bright
        // drifts underfoot.
        const grad = el('linearGradient', { id: ctx.id('ground'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: f1(horizon), x2: 0, y2: H }, ctx.defs);
        groundStops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 0.25 }, grad), el('stop', { offset: 1 }, grad)];
        el('rect', { y: f1(horizon), width: W, height: H - horizon, fill: `url(#${ctx.id('ground')})` }, ctx.layer);
        const paint = painter(ctx.layer, pre);

        // The house, turned to show its front and one gable end.
        const [hx, hz] = HOUSE;
        T = frame(hx, hz, -0.45);
        houseBand = bandAt(hz);

        // Drifts: long low ripples in the snow, some catching the light and
        // some in shade, faint under everything else.
        const drifts = el('g', { opacity: 0.45 }, ctx.layer), dp = painter(drifts, pre), dr = rng(881);
        for (let i = 0; i < 70; i++) {
          const z = lerp(cz + 8, 115, dr() ** 1.5), x = cx + (dr() - 0.5) * 2 * cam.reach(z), len = lerp(3, 9, dr()), th = lerp(0.12, 0.3, dr());
          const side = dr() < 0.5 ? 0 : 1, b = bandAt(z);
          const line = Array.from({ length: 7 }, (_, s) => {
            const u = s / 6, [sx, sy] = cam.at([x + len * (u - 0.5), 0, z + Math.sin(u * Math.PI) * 0.6]);
            return [sx, sy, th * Math.sin(Math.PI * u) * cam.scale(z) * 0.3];
          });
          dp.draw(tone.cls(SNOW, side ? [0.3, 0.6, -0.7] : [-0.3, 0.9, 0.3], b), [...line.map(([sx, sy, t]) => [sx, sy - t]), ...line.reverse().map(([sx, sy, t]) => [sx, sy + t])]);
        }
        dp.flush();

        // The trodden path from the door out toward the viewer.
        const door = T.point([-X + DOOR, 0, -Z - 0.8]), pathEnd = [cx + lerp(-1.5, -3, n), 0, cz + 2.5];
        const mid = [lerp(door[0], pathEnd[0], 0.5) + 3, 0, lerp(door[2], pathEnd[2], 0.5)];
        const centre = Array.from({ length: 21 }, (_, s) => {
          const u = s / 20, q = (a, b, c) => (1 - u) ** 2 * a + 2 * (1 - u) * u * b + u * u * c;
          return [q(door[0], mid[0], pathEnd[0]), q(door[2], mid[2], pathEnd[2])];
        });
        const edges = [0.55, -0.55].map(off => centre.map(([x, z], s) => {
          const [nx, nz] = centre[Math.min(20, s + 1)], [px, pz] = centre[Math.max(0, s - 1)], l = Math.hypot(nx - px, nz - pz) || 1;
          const w = off * lerp(1, 1.3, s / 20);
          return cam.at([x - ((nz - pz) / l) * w, 0, z + ((nx - px) / l) * w]);
        }));
        paint.draw(tone.cls(TRODDEN, [0, 1, 0], bands[1]), [...edges[0], ...edges[1].reverse()]);
        paint.flush();

        // The house's shadow on the snow, shaped by the sun each render.
        shadow = el('path', {}, ctx.layer);

        // Pieces to draw far to near: { z, faces, extras }; faces are
        // [stage, class, screen points].
        const near = [], far = [];
        // The cabin.
        const faces = [], halos = [], pools = [];
        const sk = {
          face(stage, paint, pts, nrm) {
            const world = pts.map(T.point), normal = T.normal(nrm);
            if (!cam.faces(normal, world[0])) return;
            faces.push([stage, tone.cls(paint, normal, houseBand), world.map(cam.at)]);
          },
          lamp(pts, nrm, room) {
            const world = pts.map(T.point);
            if (cam.faces(T.normal(nrm), world[0])) faces.push([3, `w-${room}`, world.map(cam.at)]);
          },
          halo(center, nrm, size, room) {
            const w = T.point(center);
            if (cam.faces(T.normal(nrm), w)) halos.push([cam.at(w), size * cam.scale(w[2]), room]);
          },
          pool(center, nrm, width, room) {
            const normal = T.normal(nrm);
            const c = T.point(center);
            if (!cam.faces(normal, c)) return;
            // A fan of light on the snow, from the wall out along its normal.
            const along = [-normal[2], 0, normal[0]], out = 4.5;
            const pt = (s, o) => cam.at([c[0] + along[0] * s + normal[0] * o, 0, c[2] + along[2] * s + normal[2] * o]);
            pools.push([[pt(-width / 2 - 0.2, 0), pt(width / 2 + 0.2, 0), pt(width / 2 + 1.6, out), pt(-width / 2 - 1.6, out)], pt(0, 0), pt(0, out), room]);
          },
        };
        cabin(sk);
        // Pools of window light lie on the snow, under the house and trees.
        pools.forEach(([pts, [x1, y1], [x2, y2], room], i) => {
          const id = ctx.id(`pool${i}`), g = el('linearGradient', { id, gradientUnits: 'userSpaceOnUse', x1: f1(x1), y1: f1(y1), x2: f1(x2), y2: f1(y2) }, ctx.defs);
          [[0, 0.55], [0.35, 0.22], [1, 0]].forEach(([offset, o]) => el('stop', { offset, 'stop-color': LAMP, 'stop-opacity': o }, g));
          el('path', { d: silhouette([pts]), fill: `url(#${id})`, class: `${pre}q-${room}` }, ctx.layer);
        });
        const halo = el('radialGradient', { id: ctx.id('halo') }, ctx.defs);
        [[0, 0.5], [0.4, 0.16], [1, 0]].forEach(([offset, o]) => el('stop', { offset, 'stop-color': LAMP, 'stop-opacity': o }, halo));
        near.push({ z: Math.hypot(hx - cx, hz - cz), faces, extras: parent => halos.forEach(([[x, y], r, room]) =>
          el('circle', { cx: f1(x), cy: f1(y), r: f1(r), fill: `url(#${ctx.id('halo')})`, class: `${pre}h-${room}` }, parent)) });

        // One spruce standing at (x, z), `hm` meters tall, as faces.
        const tree = (x, z, hm, r) => {
          const [sx, sy] = cam.at([x, 0, z]), b = bandAt(z), out = [];
          spruce(sx, sy, hm * cam.scale(z), r).forEach(([body, snow], side) => {
            out.push([0, tone.cls(NEEDLES, NEEDLE_N[side], b), body]);
            snow.forEach(s => out.push([1, tone.cls(SNOW, SNOWCAP_N[side], b), s]));
          });
          return out;
        };
        // Clear of the house, with room for its eaves and a little yard.
        const nearHouse = (x, z) => Math.hypot(x - hx, z - hz) < 12;
        for (let i = 0, z = 12; z < Z_FAR; i++) {
          const rr = rng(5100 + i * 7919);
          rr(); rr();
          const g = Math.max(1, z / 60), spacing = 4.5 * g, period = 5.5 * g, off = rr() * period, reach = cam.reach(z) + 8 * g;
          const rowFaces = [];
          for (let k = Math.floor((cx - reach - off) / period); k <= Math.floor((cx + reach - off) / period); k++) {
            const r = rng(1 + ((i * 100003 + (k + 10000) * 1009) % 2147483000));
            r(); r();
            const x = off + (k + 0.5) * period + (r() - 0.5) * 0.8 * period, tz = z + (r() - 0.5) * 0.8 * spacing;
            if (r() < 0.12 || inClearing(x, tz) || nearHouse(x, tz) || tz - cz < 4 || Math.abs(x - cx) - 4 > cam.reach(tz)) continue;
            const t = tree(x, tz, lerp(9, 19, r()), r);
            if (cam.depth(tz) < NEAR) near.push({ z: Math.hypot(x - cx, tz - cz), faces: t });
            else rowFaces.push(...t);
          }
          if (rowFaces.length) far.push(rowFaces);
          z += spacing;
        }

        const draw = painter(ctx.layer, pre);
        for (const faces of far.reverse()) faces.sort(byStage).forEach(([, cls, pts]) => draw.draw(cls, pts));
        near.sort((a, b) => b.z - a.z);
        for (const piece of near) {
          piece.faces.sort(byStage).forEach(([, cls, pts]) => draw.draw(cls, pts));
          if (piece.extras) { draw.flush(); piece.extras(ctx.layer); }
        }
        draw.flush();

        // Chimney smoke: soft puffs rising from the chimney top, growing and
        // fading as they climb and bending off with the wind.
        const puff = el('radialGradient', { id: ctx.id('puff') }, ctx.defs);
        puffStops = [[0, 0.9], [0.55, 0.45], [1, 0]].map(([offset, o]) => el('stop', { offset, 'stop-opacity': o }, puff));
        const smoke = el('g', { fill: `url(#${ctx.id('puff')})` }, ctx.layer);
        puffs = Array.from({ length: PUFFS }, () => el('circle', {}, smoke));
        wind = noise1D(907);
        wobble = fbm(911, 2);
      },
      render({ p, h, minutes, sun, moon }) {
        const glow = aurora.glow(h) * p.stars, L = lightDir({ sun, moon }, layout.W);
        const rules = [tone.rules(pre, p, L, glow)];
        // Lit windows barely show against daylight and glow once it's dark;
        // their light on the snow and in the air only shows in the dark.
        const dark = clamp01(p.dim / 0.7);
        for (const [room, spans] of Object.entries(LIGHTS)) {
          const on = litAt(h, spans);
          rules.push(`.${pre}w-${room}{fill:${LAMP};opacity:${(on * lerp(0.1, 0.95, dark)).toFixed(3)}}`,
                     `.${pre}q-${room}{opacity:${(on * dark).toFixed(3)}}`, `.${pre}h-${room}{opacity:${(on * dark * 0.8).toFixed(3)}}`);
        }
        style.textContent = rules.join('');

        const { horizon, H } = layout, ground = shaded(p, SNOW, 0.28 + 0.72 * Math.max(0, L[1]), glow);
        groundStops[0].setAttribute('stop-color', hazed(p, ground, 1, horizon));
        groundStops[1].setAttribute('stop-color', hazed(p, ground, 0.35, horizon + (H - horizon) * 0.25));
        groundStops[2].setAttribute('stop-color', ground);

        // The shadow: the house's outline cast along the sunlight onto the
        // snow, fading in and out with the sun.
        const sunny = sun.up ? sun.edge * clamp01((0.5 - p.dim) / 0.4) : 0;
        if (sunny > 0.01) {
          const cast = OUTLINE.map(T.point).map(([x, y, z]) => [x - (L[0] * y) / L[1], z - (L[2] * y) / L[1]]);
          const pts = hull(cast).map(([x, z]) => cam.at([x, 0, Math.max(z, cam.from[1] + 3)]));
          const { d, y } = houseBand;
          setAttrs(shadow, { d: silhouette([pts]), fill: hazed(p, shaded(p, SNOW, 0.1, glow), d, y), opacity: (sunny * 0.8).toFixed(3), visibility: 'visible' });
        } else shadow.setAttribute('visibility', 'hidden');

        // Smoke: each puff climbs from the chimney over PUFF_MIN minutes,
        // then starts over, while the wind swings the plume from side to side.
        const color = mix(shaded(p, SNOW, 0.55, glow), SMOKE, 0.2 * (1 - p.dim));
        puffStops.forEach(s => s.setAttribute('stop-color', color));
        const top = T.point([CHIMNEY[0], CHIMNEY_TOP + 0.25, CHIMNEY[1]]), lean = (wind(h / 3) - 0.5) * 2.4;
        puffs.forEach((c, i) => {
          const s = ((i + minutes / PUFF_MIN) % PUFFS) / PUFFS, y = top[1] + s * 14;
          const sway = (wobble(y * 0.2 + minutes / 50) - 0.5) * 3 * s;
          const P = [top[0] + lean * 10 * s ** 1.5 + sway, y, top[2] + s * 4];
          const [cx, cy] = cam.at(P), r = (0.4 + 2.4 * s) * cam.scale(P[2]);
          const o = smooth(clamp01(s / 0.05)) * (1 - s) ** 1.5 * 0.55;
          setAttrs(c, { cx: f1(cx), cy: f1(cy), r: f1(r), opacity: o.toFixed(3) });
        });
      },
    };
  }
  const PUFFS = 16, PUFF_MIN = 2.5;

  WP.registerScene('northern-lights', {
    title: 'Northern Lights',
    // Far north and far from any town, seen facing the pole: a clear sky, but
    // short of pristine, as the snow's light brightens the air and hides the
    // faintest stars.
    sky: { latitude: 66, facing: 'north', clarity: 0.85 },
    sun: { rise: 8.6, set: 15.4 },   // a short winter day
    palette: PALETTE,
    layout: ({ n }) => ({
      // Low in the view, so the house stands near the bottom of the page:
      // about a quarter of the view is the clearing, the rest sky.
      horizon: lerp(810, 792, n),
    }),
    components: () => {
      // The aurora lights the snow below it, so the woods follow its glow.
      // Curtains back to front: a quiet arc early in the evening, the main
      // display building to a burst of tall rays just before midnight, a high
      // band after it, and a patchy, pulsing glow from the small hours until
      // near dawn.
      const aurora = C.aurora({ curtains: [
        { active: [17.4, 19.0, 21.2], strength: 0.55, base: 170, height: 120, folds: 22, wavelength: 460, rays: 9,  tilt: -0.04, drift: 16,  span: [-0.2, 1.1], seed: 11 },
        { active: [23.0, 24.4, 26.2], strength: 0.7,  base: 300, height: 230, folds: 50, wavelength: 340, rays: 8,  tilt: 0.05,  drift: 22,  span: [0.1, 1.3],  seed: 37 },
        { active: [22.2, 23.7, 25.8], strength: 1,    base: 140, height: 300, folds: 70, wavelength: 260, rays: 6,  tilt: 0.06,  drift: -28, fringe: 1,    seed: 23 },
        { active: [25.2, 27.4, 30.6], strength: 0.5,  base: 210, height: 160, folds: 90, wavelength: 200, rays: 14, tilt: -0.02, drift: -12, span: [-0.3, 0.8], seed: 41 },
      ] });
      return [
        C.sky(),
        C.stars(),
        C.milkyWay(),
        aurora,
        C.horizonGlow(),
        C.meteors({ times: [21.6, 23.1, 0.4, 1.9, 3.2, 4.4] }),
        mountains([
          { d: 0.8, lift: 30, h: 200, wl: 230, seed: 601 },
          { d: 0.68, lift: 10, h: 110, wl: 150, seed: 613 },
        ], aurora),
        woods(aurora),
      ];
    },
  });
})();
