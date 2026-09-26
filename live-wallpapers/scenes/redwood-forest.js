// Redwood forest in fog: no sky and no horizon, only columns of redwood
// trunks receding row after row into thick fog. Every trunk rises out of the
// top of the view and fades upward into the fog, so the upper part of the
// view stays soft and mostly fog. Nearer trunks show bark grooves and
// drooping foliage sprays, sword ferns cover the forest floor, and by day
// shafts of light slant through the fog from the sun's side. Two huge trunks
// and big ferns frame the view up close.
//
// The fog is the `sky` component with a fog palette; each row blends toward
// the fog color at its own height (see `skyAt`), more with distance and more
// toward the top. Trunks are placed from the left edge with per-trunk seeds,
// so a resize adds or trims trunks at the right without reshaping any.
(() => {
  const WP = window.Wallpaper;
  const { el, lerp, smooth, clamp01, fbm, rng, mix, skyAt, along, needle, silhouette, scatterAlong } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors). sky: the fog, top/middle/bottom; bark,
  // foliage, floor: the nearest trunks, greenery and ground before fog; glow:
  // the light shafts' color with glowA strength; fog: how thick the fog is
  // (1 by day, thinning at night so the grove stands dark against the sky);
  // stars: night visibility of the stars behind the trees.
  const PALETTE = [
    { h: 0,    sky: ['#0b1020', '#111a2c', '#18233a'], bark: '#0a0708', foliage: '#060b08', floor: '#07080a', glow: '#8fa0c8', glowA: 0, fog: 0.5, stars: 1 },
    { h: 4.5,  sky: ['#0e1426', '#152036', '#1d2a44'], bark: '#0c0909', foliage: '#070c0a', floor: '#08090c', glow: '#9aa8d0', glowA: 0, fog: 0.55, stars: 1 },
    // Dawn: the fog near eye level warms toward the east while it stays thin
    // and the trees stay dark, so they stand as silhouettes against the glow
    // until the fog thickens and the scene brightens after sunrise.
    { h: 5.2,  sky: ['#141a36', '#2e3256', '#8a6a86'], bark: '#0b0809', foliage: '#070b09', floor: '#08090b', glow: '#e89aa8', glowA: 0.35, fog: 0.5, stars: 0.7 },
    { h: 5.9,  sky: ['#2c3462', '#8a6f8c', '#f2b494'], bark: '#120d0d', foliage: '#0b110d', floor: '#0d0c0d', glow: '#ffc896', glowA: 0.8,  fog: 0.55, stars: 0.15 },
    { h: 6.6,  sky: ['#b8a8a8', '#d8c0b0', '#e8d2bc'], bark: '#3a2218', foliage: '#1c2a1e', floor: '#2a2018', glow: '#ffe0b0', glowA: 0.8, fog: 1, stars: 0 },
    { h: 8,    sky: ['#c8d0cc', '#dce0d8', '#e8e6dc'], bark: '#4a2a1c', foliage: '#23382a', floor: '#2e2418', glow: '#fff4d8', glowA: 0.7, fog: 1, stars: 0 },
    { h: 12,   sky: ['#d4dcd8', '#e2e6e0', '#eceee6'], bark: '#52301f', foliage: '#2a4230', floor: '#34291c', glow: '#ffffff', glowA: 0.5, fog: 1, stars: 0 },
    { h: 16,   sky: ['#d8d4c4', '#e4dcc8', '#ece2cc'], bark: '#4e2c1c', foliage: '#283e2c', floor: '#32271a', glow: '#fff0c8', glowA: 0.7, fog: 1, stars: 0 },
    { h: 18.6, sky: ['#b89898', '#d8a898', '#e8bc9c'], bark: '#3a2018', foliage: '#1e2c22', floor: '#281c16', glow: '#ffc890', glowA: 0.9, fog: 1, stars: 0 },
    { h: 19.6, sky: ['#4e4460', '#6e5a74', '#8e7080'], bark: '#1e1414', foliage: '#121a16', floor: '#161214', glow: '#f0a090', glowA: 0.3, fog: 0.85, stars: 0.3 },
    { h: 20.6, sky: ['#161a30', '#1e2440', '#28304c'], bark: '#0e0a0a', foliage: '#080e0c', floor: '#0a0a0e', glow: '#8a90c0', glowA: 0.05, fog: 0.6, stars: 0.85 },
    { h: 22,   sky: ['#0b1020', '#111a2c', '#18233a'], bark: '#0a0708', foliage: '#060b08', floor: '#07080a', glow: '#8fa0c8', glowA: 0, fog: 0.5, stars: 1 },
  ];

  // ---- Depth ----
  // Depth runs from 0 (at the viewer) to 1 (lost in the fog). A row's floor
  // line drops from eye level toward the bottom as it comes closer; trunks
  // and ferns shrink with distance; fog takes over with distance.
  const floorY = (d, { H, horizon }) => horizon + (H - horizon) * (1 - d) ** 1.6 * 0.95;
  const trunkWidth = d => lerp(110, 4, d ** 0.6);
  const fernSize = d => lerp(125, 10, d ** 0.7);
  const fogAt = d => Math.min(1, 0.97 * d ** 0.8);

  // ---- Shapes ----

  // Redwood trunk from `base` up past the top of the view: slowly tapering,
  // with a flared buttress at the foot, a slight lean and a gentle wobble.
  // `rough` (0–1) frays the edges like stringy bark; `dark` and `light` are
  // how many furrows and pale ridges run up it, each starting and ending at
  // its own height. Returns the outline and the furrow and ridge polygons.
  function trunk(x, base, w, rand, { rough = 0, dark = 0, light = 0 } = {}) {
    const lean = (rand() - 0.5) * 0.03;          // units across per unit up
    const wobble = fbm(Math.floor(rand() * 1e6), 2);
    const frayL = fbm(Math.floor(rand() * 1e6), 3), frayR = fbm(Math.floor(rand() * 1e6), 3);
    const axis = [];
    for (let i = 0, steps = rough ? 60 : 16; i <= steps; i++) {
      const u = i / steps, y = lerp(base, -20, u), up = base - y;
      const half = (w / 2) * (1 - 0.25 * u) + w * 0.55 * Math.exp(-up / (w * 0.9));
      axis.push([x + lean * up + (wobble(u * 3) - 0.5) * w * 0.12, y, half,
                 1 + (frayL(u * 50) - 0.5) * 0.14 * rough, 1 + (frayR(u * 50) - 0.5) * 0.14 * rough]);
    }
    const outline = [...axis.map(([cx, y, half, l]) => [cx - half * l, y]), ...axis.slice().reverse().map(([cx, y, half, , r]) => [cx + half * r, y])];
    // A furrow or ridge: a thin strip over part of the trunk's height, drifting
    // a little sideways and tapering to points at both ends.
    const strip = (minW, maxW) => {
      const from = Math.floor(rand() * axis.length * 0.6), span = Math.max(3, Math.floor(axis.length * (0.2 + rand() * 0.7)));
      const run = axis.slice(from, from + span), offset = (rand() - 0.5) * 1.6, drift = (rand() - 0.5) * 0.3, gw = w * (minW + rand() * (maxW - minW));
      const at = (cx, half, v) => cx + Math.max(-0.88, Math.min(0.88, offset + drift * v)) * half;
      const width = v => gw * Math.sin(Math.PI * v) ** 0.5;
      const v = i => i / (run.length - 1);
      return [...run.map(([cx, y, half], i) => [at(cx, half, v(i)) - width(v(i)), y]),
              ...run.map(([cx, y, half], i) => [at(cx, half, v(i)) + width(v(i)), y]).reverse()];
    };
    return {
      outline,
      dark: Array.from({ length: dark }, () => strip(0.01, 0.035)),
      light: Array.from({ length: light }, () => strip(0.008, 0.025)),
    };
  }

  // Redwood foliage spray on a trunk's side: a limb reaching out and drooping,
  // carrying a flat, ragged mass of needles with tassels hanging underneath.
  function spray(x0, y0, dir, len, rand) {
    const steps = 9, upper = [], lower = [];
    const a0 = dir * (1.45 + rand() * 0.3), droop = 0.5 + rand() * 0.4;
    let [x, y] = [x0, y0];
    for (let i = 0; i <= steps; i++) {
      const u = i / steps, th = len * (0.05 + 0.13 * Math.sin(Math.PI * Math.min(1, u * 1.2)) ** 0.6);
      upper.push([x, y - th * (i % 2 ? 0.8 + rand() * 0.4 : 0.6)]);
      lower.push([x, y + th * (i % 2 ? 1.3 + rand() * 0.6 : 0.7)]);
      [x, y] = along(x, y, a0 + dir * droop * u, len / steps);
    }
    return [...upper, ...lower.reverse()];
  }

  // One feather: a shoot fringed on both sides with flat needles angled
  // toward its tip and shortening toward the end, drawn as a single outline
  // through where the needle tips would be, with a slight saw-tooth hinting
  // at the needles.
  function feather(x, y, a, len, rand) {
    const sides = { '-1': [], 1: [] };
    for (let k = 0, m = 14; k <= m; k++) {
      const t = k / (m + 1), [px, py] = along(x, y, a, len * t);
      const reach = len * 0.2 * (1 - 0.55 * t) * (k % 2 ? 1 : 0.8) * (0.9 + rand() * 0.2);
      for (const side of [-1, 1]) sides[side].push(along(px, py, a + side * 1.0, k ? reach : reach * 0.3));
    }
    return [[...sides[-1], along(x, y, a, len), ...sides[1].reverse()]];
  }

  // Close-up redwood spray, as in life: a drooping twig with feathers (see
  // `feather`) branching forward off alternate sides, longest near its base,
  // and one more feather carrying on from its end.
  function featherSpray(x0, y0, dir, len, rand) {
    const pieces = [], twig = [], nodes = 8;
    const a0 = dir * (1.45 + rand() * 0.3), droop = 0.35 + rand() * 0.3;
    let [x, y] = [x0, y0], a = a0;
    for (let i = 0; i <= nodes; i++) {
      const u = i / nodes;
      a = a0 + dir * droop * u;
      twig.push([x, y, a]);
      if (i > 0) {
        const side = i % 2 ? 1 : -1;
        pieces.push(...feather(x, y, a + side * (0.7 + rand() * 0.2), len * 0.42 * (1 - 0.5 * u) * (0.85 + rand() * 0.25), rand));
      }
      if (i < nodes) [x, y] = along(x, y, a, (len * 0.6) / nodes);
    }
    pieces.push(...feather(x, y, a, len * 0.35, rand));
    const tw = len * 0.01;
    pieces.push([...twig.map(([tx, ty, ta]) => [tx - Math.cos(ta) * tw, ty - Math.sin(ta) * tw]),
                 ...twig.slice().reverse().map(([tx, ty, ta]) => [tx + Math.cos(ta) * tw, ty + Math.sin(ta) * tw])]);
    return pieces;
  }

  // Sword fern: arching fronds fanning out from one crown, curling outward
  // and down, each edged with leaflets.
  function fern(x, base, size, rand) {
    const fronds = [];
    for (let i = 0, n = 9 + Math.floor(rand() * 7); i < n; i++) {
      const a0 = lerp(-1.25, 1.25, (i + rand() * 0.6) / n), curl = (a0 < 0 ? -1 : 1) * (0.6 + rand() * 0.6);
      const len = size * (0.6 + rand() * 0.4), steps = 12, left = [], right = [];
      let [fx, fy] = [x, base];
      for (let k = 0; k <= steps; k++) {
        const u = k / steps, a = a0 + curl * u, w = size * 0.05 * Math.sin(Math.PI * u) ** 0.7 * (k % 2 ? 1.6 : 0.6);
        left.push([fx - Math.cos(a) * w, fy - Math.sin(a) * w]);
        right.push([fx + Math.cos(a) * w, fy + Math.sin(a) * w]);
        [fx, fy] = along(fx, fy, a, len / steps);
      }
      fronds.push([...left, ...right.reverse()]);
    }
    return fronds;
  }

  // Close-up sword fern: each frond is a thin stem carrying separate leaflets
  // down both sides, angled toward the tip and slightly curled, longest at
  // mid-frond — for ferns near enough to show them.
  function detailedFern(x, base, size, rand) {
    const pieces = [];
    for (let i = 0, n = 12 + Math.floor(rand() * 7); i < n; i++) {
      const a0 = lerp(-1.3, 1.3, (i + rand() * 0.6) / n), curl = (a0 < 0 ? -1 : 1) * (0.6 + rand() * 0.6);
      const len = size * (0.6 + rand() * 0.4), steps = 24, stem = [];
      let [fx, fy] = [x, base];
      for (let k = 0; k <= steps; k++) {
        const u = k / steps, a = a0 + curl * u;
        stem.push([fx, fy, a]);
        if (k > 1 && k < steps) {
          const leaf = size * (0.1 * Math.sin(Math.PI * u) ** 0.6 + 0.012);
          for (const side of [-1, 1]) {
            pieces.push(needle(fx, fy, a + side * (0.95 + rand() * 0.25), leaf, leaf * 0.16, side * (0.15 + rand() * 0.2)));
          }
        }
        [fx, fy] = along(fx, fy, a, len / steps);
      }
      const w = size * 0.006;
      pieces.push([...stem.map(([sx, sy, a]) => [sx - Math.cos(a) * w, sy - Math.sin(a) * w]),
                   ...stem.slice().reverse().map(([sx, sy, a]) => [sx + Math.cos(a) * w, sy + Math.sin(a) * w])]);
    }
    return pieces;
  }

  // ---- Grove ----
  // Rows of trunks, far to near, each on its own floor with ferns, fogged by
  // depth. A row either scatters trunks across the width (gap: average
  // spacing in trunk widths) or places `trunks` explicitly: { side, at:
  // [narrow, wide] trunk distance in from that edge, width }, scaled by
  // `scale` [narrow, wide]. `bark` { rough, dark, light } details the trunks
  // (see `trunk`); `sprays` { count: [min, extra], detailed } hangs foliage
  // on their sides, feathery (see `featherSpray`) when detailed; `ferns`
  // scatters ferns along the floor.
  function grove({ rows }) {
    let parts, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, n } = layout;
        parts = rows.map((row, ri) => {
          const d = row.depth, floor = floorY(d, layout), rand = rng(row.seed);
          const gradient = name => {
            const grad = el('linearGradient', { id: ctx.id(`${name}${ri}`), gradientUnits: 'userSpaceOnUse', x1: 0, y1: 0, x2: 0, y2: floor }, ctx.defs);
            return { url: `url(#${ctx.id(`${name}${ri}`)})`, stops: [0, 0.55, 1].map(offset => el('stop', { offset }, grad)) };
          };
          const bark = gradient('bark'), furrow = gradient('furrow'), ridge = gradient('ridge');

          const trunks = [], furrows = [], ridges = [], leaves = [];
          const place = (x, w, r) => {
            const t = trunk(x, floor + w * 0.3, w, r, row.bark);
            trunks.push(t.outline);
            furrows.push(...t.dark);
            ridges.push(...t.light);
            const sprays = row.sprays;
            for (let k = 0, count = sprays ? sprays.count[0] + Math.floor(r() * (sprays.count[1] + 1)) : 0; k < count; k++) {
              // Feathery sprays are scaled to the trunk they grow on: short
              // relative to a giant trunk, the way a real redwood's are.
              const y = floor * (0.35 + r() * 0.45), dir = r() < 0.5 ? -1 : 1;
              const len = sprays.detailed ? w * (0.35 + r() * 0.35) + 8 : w * (1.4 + r() * 1.6) + 12;
              leaves.push(...(sprays.detailed ? featherSpray(x + dir * w * 0.4, y, dir, len, r) : [spray(x + dir * w * 0.4, y, dir, len, r)]));
            }
          };
          if (row.trunks) {
            const k = lerp(row.scale[0], row.scale[1], n);
            row.trunks.forEach((t, i) => {
              const inset = lerp(t.at[0], t.at[1], n);
              place(t.side === 'left' ? inset : W - inset, t.width * k, rng(row.seed * 100 + i));
            });
          } else {
            const w = trunkWidth(d);
            for (let i = 0, x = -w * 2 + rand() * w * row.gap; x < W + w * 2; i++) {
              const r = rng(row.seed * 1000 + i);
              place(x, w * (0.75 + r() * 0.5), r);
              x += w * row.gap * (0.6 + r() * 0.8);
            }
          }

          // Ground and ferns: a gently uneven floor running to the bottom edge,
          // ferns scattered along it inland from the right edge (see
          // `scatterAlong`), so a resize slides them without reshaping.
          const bumps = fbm(row.seed + 7, 3), groundY = x => floor + (bumps(x / 60) - 0.5) * (2 + 6 * (1 - d));
          let ground = `M-4 ${H + 4}`;
          for (let x = -4; x <= W + 4; x += 3) ground += `L${x} ${groundY(x).toFixed(1)}`;
          ground += `L${W + 4} ${H + 4}Z`;
          // Two tiers of ferns: one along the floor line, a larger one lower
          // down covering the ground in front of it.
          let fernPaths = '';
          if (row.ferns) {
            const size = fernSize(d);
            for (const [tier, grow, drop] of [[0, 1, 0], [1, 1.25, 0.55]]) {
              fernPaths += scatterAlong({ size: size * grow, gap: size * grow * 0.6, clearings: 0.15, groupScale: 120, margin: 1, vary: [0.45, 1.1] },
                { yAt: groundY, tipX: W + size, layout }, row.seed + 11 + tier * 17,
                (x, crest, s, r) => silhouette(fern(x, crest + s * drop + r() * s * 0.3, s, r)));
            }
          }

          const g = el('g', {}, ctx.layer);
          el('path', { d: silhouette(trunks), fill: bark.url }, g);
          if (furrows.length) el('path', { d: silhouette(furrows), fill: furrow.url }, g);
          if (ridges.length) el('path', { d: silhouette(ridges), fill: ridge.url }, g);
          const groundEl = el('path', { d: ground }, g);
          const foliage = el('path', { d: silhouette(leaves) + fernPaths }, g);
          return { d, floor, bark, furrow, ridge, groundEl, foliage };
        });
      },
      render(frame) {
        const { p } = frame, { H } = layout;
        // Furrows are the bark in shadow; ridges its paler, weathered fibers.
        // Both only stand out in daylight: at night the bark is near-black and
        // any fixed contrast would draw them as glowing or inked stripes.
        const daylight = 1 - p.stars;
        const furrowColor = mix(p.bark, '#000000', 0.45 * daylight), ridgeColor = mix(p.bark, '#d9b49a', 0.3 * daylight);
        for (const { d, floor, bark, furrow, ridge, groundEl, foliage } of parts) {
          const f = fogAt(d) * p.fog;
          // Fog thickens up the trunk: none extra at the floor, most at the top.
          const shades = [[0, f + (1 - f) * 0.85], [floor * 0.55, f + (1 - f) * 0.4], [floor, f]];
          shades.forEach(([y, amount], i) => {
            bark.stops[i].setAttribute('stop-color', mix(p.bark, skyAt(p, y, H), amount));
            furrow.stops[i].setAttribute('stop-color', mix(furrowColor, skyAt(p, y, H), amount));
            ridge.stops[i].setAttribute('stop-color', mix(ridgeColor, skyAt(p, y, H), amount));
          });
          groundEl.setAttribute('fill', mix(p.floor, skyAt(p, floor, H), f));
          // Ferns and sprays hold a little more of their own color than the
          // trunks around them, so the floor reads as dark greenery in the fog.
          foliage.setAttribute('fill', mix(p.foliage, skyAt(p, floor * 0.7, H), f * 0.75));
        }
      },
    };
  }

  // ---- Light shafts ----
  // Soft beams slanting down through the fog from the side of their `source`
  // — the sun by day, in the palette's glow color, or the moon by night, in
  // pale moonlight — while it is up: brightest near the top and fading toward
  // the floor. Drawn between the
  // far and near rows, so near trunks stand in front of the light. They only
  // show while the sun is well to one side (strongest morning and evening):
  // near midday they would stand upright and read as pale ghost trunks, so
  // they fade out as the slant flattens.
  function lightShafts({ source = 'sun', count = 5, seed = 71 } = {}) {
    let beams, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const r = rng(seed);
        beams = Array.from({ length: count }, (_, i) => {
          const id = ctx.id(`shaft${i}`);
          const grad = el('linearGradient', { id, gradientUnits: 'userSpaceOnUse', x1: 0, y1: 0, x2: 0, y2: layout.H }, ctx.defs);
          const stops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 0.4 }, grad), el('stop', { offset: 1, 'stop-opacity': 0 }, grad)];
          return { path: el('path', { fill: `url(#${id})` }, ctx.layer), stops, at: (i + 0.2 + r() * 0.6) / count, width: 50 + r() * 70, strength: 0.5 + r() * 0.5 };
        });
      },
      render(frame) {
        const { W, H } = layout, { p } = frame, body = frame[source];
        // Light travels away from its source: from the left while it is in the
        // east, from the right once it is in the west.
        const slant = (0.5 - body.x / W) * 1.0;
        const angled = smooth(clamp01((Math.abs(slant) - 0.08) / 0.15));
        const strength = source === 'sun' ? p.glowA : p.stars * 0.6;
        const color = source === 'sun' ? p.glow : '#cfd8ff';
        const light = body.up ? strength * body.edge * angled : 0;
        const f = v => v.toFixed(1);
        for (const b of beams) {
          const top = b.at * W - slant * H * 0.3, bottom = top + slant * H, wt = b.width, wb = b.width * 3;
          b.path.setAttribute('d', `M${f(top - wt / 2)} -10L${f(top + wt / 2)} -10L${f(bottom + wb / 2)} ${H}L${f(bottom - wb / 2)} ${H}Z`);
          b.stops.forEach((s, i) => {
            s.setAttribute('stop-color', color);
            if (i < 2) s.setAttribute('stop-opacity', (light * b.strength * (i ? 0.11 : 0.15)).toFixed(3));
          });
        }
      },
    };
  }

  // ---- Fog veil ----
  // Fog drawn over the whole grove, densest at the top edge and clearing
  // partway down, so the upper part of the view stays soft and quiet behind
  // UI however close the trunks and sprays up there are.
  function fogVeil({ reach = 0.45, strength = 0.8 } = {}) {
    let stops, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const grad = el('linearGradient', { id: ctx.id('veil'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: 0, x2: 0, y2: layout.H * reach }, ctx.defs);
        stops = [0, 0.5, 1].map(offset => el('stop', { offset }, grad));
        el('rect', { fill: `url(#${ctx.id('veil')})`, width: layout.W, height: layout.H * reach }, ctx.layer);
      },
      render({ p }) {
        const { H } = layout;
        [[0, strength * p.fog], [0.5, strength * 0.35 * p.fog], [1, 0]].forEach(([t, opacity], i) => {
          stops[i].setAttribute('stop-color', skyAt(p, H * reach * t, H));
          stops[i].setAttribute('stop-opacity', opacity.toFixed(3));
        });
      },
    };
  }

  // Rows far to near. The last row is the pair of huge trunks framing the view:
  // in a sidebar strip they stand mostly past the edges at 60% size, so the
  // forest stays visible between them.
  // Detail grows toward the viewer: far rows are plain columns in the fog,
  // middle rows gain furrows and simple sprays, and the nearest row and the
  // framing trunks get frayed edges, dense furrows and pale ridges, and
  // feathery sprays.
  const FAR = [
    { depth: 1,    gap: 4,   seed: 701 },
    { depth: 0.86, gap: 4.5, seed: 709 },
    { depth: 0.72, gap: 5,   seed: 719, ferns: true, sprays: { count: [0, 3] } },
    { depth: 0.58, gap: 5.5, seed: 727, ferns: true, sprays: { count: [0, 3] }, bark: { dark: 3 } },
  ];
  const NEAR = [
    { depth: 0.44, gap: 6,   seed: 733, ferns: true, sprays: { count: [1, 4] }, bark: { rough: 0.4, dark: 7, light: 3 } },
    { depth: 0.3,  gap: 7,   seed: 739, ferns: true, sprays: { count: [1, 4] }, bark: { rough: 0.6, dark: 9, light: 5 } },
    { depth: 0.17, gap: 8,   seed: 743, ferns: true, sprays: { count: [1, 3], detailed: true }, bark: { rough: 1, dark: 12, light: 7 } },
    { depth: 0.04, seed: 751, scale: [0.6, 1], sprays: { count: [7, 5], detailed: true }, bark: { rough: 1, dark: 22, light: 12 },
      trunks: [{ side: 'left', at: [-22, 70], width: 120 }, { side: 'right', at: [-30, 150], width: 150 }] },
  ];

  // Big, detailed ferns on the ground right in front of the viewer, farther
  // (smaller, lighter) ones first.
  const FRONT_FERNS = [
    { side: 'left',  at: [55, 760],  size: 160, lift: 16, shade: 0.14, seed: 791 },
    { side: 'right', at: [60, 1120], size: 150, lift: 16, shade: 0.14, seed: 797 },
    { side: 'right', at: [70, 900],  size: 170, lift: 14, shade: 0.15, seed: 779 },
    { side: 'left',  at: [100, 560], size: 150, lift: 12, shade: 0.18, seed: 769 },
    { side: 'right', at: [110, 620], size: 200, lift: 8,  shade: 0.2,  seed: 773 },
    { side: 'left',  at: [-20, 380], size: 180, lift: 6,  shade: 0.22, seed: 787 },
    { side: 'left',  at: [30, 170],  size: 230, shade: 0.25, seed: 761 },
    { side: 'right', at: [36, 280],  size: 260, shade: 0.3,  seed: 767 },
  ];

  WP.registerScene('redwood-forest', {
    title: 'Redwood Forest',
    sky: { latitude: 41, clarity: 0.5 },   // clarity: damp forest air
    palette: PALETTE,
    layout: ({ n }) => ({ horizon: lerp(610, 560, n) }),   // eye level, where the farthest rows stand
    components: () => [
      C.sky(),
      // Warm light at eye level on the sun's side: before sunrise it sits in
      // the east (left), where the dawn glows behind the trunks.
      C.horizonGlow(),
      // Behind every tree, so they only show through gaps once the night fog thins.
      C.stars(),
      grove({ rows: FAR }),
      lightShafts(),
      lightShafts({ source: 'moon', count: 4, seed: 83 }),
      grove({ rows: NEAR }),
      fogVeil(),
      C.foreground({
        items: FRONT_FERNS,
        draw: (item, x, base, size, rand) => silhouette(detailedFern(x, base, size, rand)),
        scale: [0.6, 1],
        sink: 4,
        color: p => p.foliage,
        // The strip under the ferns is more fern cover, not bare earth: dark
        // green with a finely jagged, leafy top edge.
        ground: { seed: 773, depth: [26, 40], roll: [[40, 12], [6, 5], [1.5, 7]], shade: 0.4, color: p => p.foliage },
      }),
    ],
  });
})();
