// Mauna Loa observatory: standing on the summit above a sea of clouds.
// Nearly the whole view is sky; the bare volcanic summit fills the lower
// quarter, rising to a plateau on the right where a white observatory dome
// stands beside a small tank tower, with a road winding down the slope. Below
// the summit, banks of cloud stretch to the horizon. At night the pristine
// sky fills with stars, the Milky Way and a glow of airglow on the horizon. East (sunrise) is on the left, west on the right.
//
// The summit is anchored to the right edge and the cloud sea to the left,
// with per-puff seeds, so a resize slides or trims them without reshaping.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, lerp, smooth, clamp01, fbm, rng, mix, desaturate, skyAt, silhouette } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors). sky: top/mid/horizon; cloud: the cloud
  // sea's sunlit tops and shaded undersides (also contrails); land/mid/haze:
  // the summit near to far; dome: the observatory's white paint in this
  // light; glow: horizon glow with glowA strength; stars: night visibility.
  const PALETTE = [
    { h: 0,    sky: ['#02040e', '#070c24', '#131a3a'], cloud: ['#1c2340', '#0c1128'], land: '#050407', mid: '#0a0810', haze: '#1a1c30', dome: '#14161e', glow: '#3a3f7a', glowA: 0,    stars: 1    },
    { h: 4.5,  sky: ['#03050f', '#0a1028', '#1a2244'], cloud: ['#222a4a', '#0e1430'], land: '#060508', mid: '#0c0a12', haze: '#1e2036', dome: '#15171f', glow: '#4a4a8a', glowA: 0.1,  stars: 1    },
    { h: 5.6,  sky: ['#141c46', '#3c3e78', '#c08aa0'], cloud: ['#8a7a9c', '#3a3a60'], land: '#1a1016', mid: '#2c1c26', haze: '#6a5a7c', dome: '#9a98b0', glow: '#f09aa8', glowA: 0.5,  stars: 0.4  },
    { h: 6.6,  sky: ['#2e4c94', '#b88aa8', '#ffc890'], cloud: ['#ffd8c0', '#a88ca8'], land: '#3a2018', mid: '#5a3428', haze: '#c09a90', dome: '#f4dcc8', glow: '#ffd08a', glowA: 1,    stars: 0    },
    { h: 8,    sky: ['#2a6cc8', '#6aaae0', '#d8ecf6'], cloud: ['#ffffff', '#c4d0de'], land: '#4a2e22', mid: '#6a4434', haze: '#b8a8a4', dome: '#f0f4f8', glow: '#fff0c8', glowA: 0.4,  stars: 0    },
    { h: 12,   sky: ['#1a5cc4', '#4a98e0', '#c8e4f6'], cloud: ['#ffffff', '#c8d4e2'], land: '#52342a', mid: '#704a3a', haze: '#bcb0ae', dome: '#f4f6f8', glow: '#ffffff', glowA: 0.3,  stars: 0    },
    { h: 16,   sky: ['#2462c4', '#5aa0e0', '#e8e8e0'], cloud: ['#fffaf0', '#ccd0da'], land: '#4e3024', mid: '#6c4434', haze: '#c4aea0', dome: '#f4f0ea', glow: '#ffe0a0', glowA: 0.5,  stars: 0    },
    { h: 18.6, sky: ['#1e3a8a', '#6a84c0', '#ffb070'], cloud: ['#ffd0b0', '#9a88a8'], land: '#3a1c14', mid: '#5c2e22', haze: '#c88a78', dome: '#f8d8c0', glow: '#ffb060', glowA: 1,    stars: 0    },
    { h: 19.6, sky: ['#0e1850', '#3a3c7c', '#d87a70'], cloud: ['#a0788c', '#4a3e64'], land: '#140c10', mid: '#24161c', haze: '#6a4a64', dome: '#8a7c90', glow: '#f08070', glowA: 0.55, stars: 0.3  },
    { h: 20.6, sky: ['#050a26', '#141c48', '#2e2c5a'], cloud: ['#2e3056', '#141834'], land: '#07060a', mid: '#0e0c14', haze: '#262640', dome: '#1c1e2a', glow: '#6a5a9a', glowA: 0.12, stars: 0.85 },
    { h: 22,   sky: ['#02040e', '#070c24', '#131a3a'], cloud: ['#1c2340', '#0c1128'], land: '#050407', mid: '#0a0810', haze: '#1a1c30', dome: '#14161e', glow: '#3a3f7a', glowA: 0,    stars: 1    },
  ];

  const f1 = v => v.toFixed(1);
  // A well-mixed seed for item i of a set: consecutive plain seeds give `rng`
  // nearly the same first draws, which lines items up or makes them alike.
  const itemSeed = (seed, i) => {
    let h = Math.imul(seed ^ 0x9e3779b9, 0x85ebca6b) ^ Math.imul(i + 1, 0xc2b2ae35);
    h = Math.imul(h ^ (h >>> 13), 0x27d4eb2f);
    return ((h ^ (h >>> 16)) >>> 0) % 2147483646 + 1;
  };
  const vGradient = (ctx, name, y1, y2, offsets = [0, 1]) => {
    const grad = el('linearGradient', { id: ctx.id(name), gradientUnits: 'userSpaceOnUse', x1: 0, y1, x2: 0, y2 }, ctx.defs);
    return { url: `url(#${ctx.id(name)})`, stops: offsets.map(offset => el('stop', { offset }, grad)) };
  };

  // ---- Cloud sea ----
  // Bands of billowing cloud tops from the horizon toward the summit, far to
  // near. Each band's top edge is the union of puffs of very different sizes,
  // from small tufts to big billows and the odd taller heap, big ones
  // sprouting smaller puffs on top; the band's baseline rolls, leaving
  // troughs that show the band behind. We look down on the sea from above
  // it, so puffs are squashed flat — flattest toward the horizon — and no top
  // rises above a line just below the horizon. Puffs grow and sit lower as
  // bands come closer; tops are sunlit, undersides shaded, and far bands haze
  // into the sky. Puffs are placed from the left edge with their own seeds.
  const BANDS = [
    { below: 2,  puff: 6,  haze: 0.6,  seed: 811 },
    { below: 10, puff: 12, haze: 0.45, seed: 821 },
    { below: 24, puff: 22, haze: 0.3,  seed: 831 },
    { below: 44, puff: 36, haze: 0.15, seed: 841 },
    { below: 72, puff: 55, haze: 0.05, seed: 851 },
  ];
  // A distant volcanic cone rises out of the cloud sea on the left, drawn
  // before the nearest band so its billows bury the cone's base and set it
  // apart from the summit.
  const CONE_BEHIND = 4;   // index of the first band drawn in front of the cone
  function cloudSea() {
    let bands, layout, cone;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, n, horizon } = layout;
        const drawCone = () => {
          // A fixed size at any width; only its position moves, steadily
          // right as the window widens. In a 150-unit strip the peak sits
          // past the left edge and its right shoulder shows, so it never
          // dominates the background.
          const rough = fbm(873, 3), coneW = 300, height = 80;
          const coneX = (W - 150) * 0.31 - 130, base = horizon + 90;
          cone = vGradient(ctx, 'cone', base - height, base);
          let d = `M${f1(coneX - coneW * 1.6)} ${f1(base + 60)}`;
          for (let x = coneX - coneW * 1.6; x <= coneX + coneW * 1.6; x += 3) {
            const u = (x - coneX) / coneW, peak = Math.abs(u) < 1 ? height * Math.cos(u * Math.PI / 2) ** 1.6 : 0;
            d += `L${f1(x)} ${f1(base + Math.max(0, Math.abs(u) - 0.8) * 60 - peak + (rough(x / 30) - 0.5) * 3)}`;
          }
          el('path', { d: d + `L${f1(coneX + coneW * 1.6)} ${f1(base + 60)}Z`, fill: cone.url }, ctx.layer);
        };
        bands = BANDS.map((b, bi) => {
          if (bi === CONE_BEHIND) drawCone();
          const base = horizon + b.below, roll = fbm(b.seed + 3, 3);
          const squash = lerp(0.1, 0.22, bi / (BANDS.length - 1)), ceiling = horizon + b.below * 0.4;
          const baseAt = x => base + (roll(x / (b.puff * 9)) - 0.5) * b.puff * 0.8 * squash;
          const puffs = [];
          for (let i = 0, x = -b.puff * 3; x < W + b.puff * 3; i++) {
            const r = rng(itemSeed(b.seed, i));
            const tower = r() < 0.035;
            const radius = b.puff * (0.3 + r() ** 2 * 1.4) * (tower ? 1.5 : 1);
            const cy = baseAt(x) + radius * squash * (0.2 + r() * 0.4);
            puffs.push([x, cy, radius]);
            // Big puffs sprout a few smaller ones on top, like cauliflower.
            if (radius > b.puff * 0.9) {
              for (let k = 0, count = 1 + Math.floor(r() * 3); k < count; k++) {
                const a = (r() - 0.5) * 1.6, sub = radius * (0.3 + r() * 0.25);
                puffs.push([x + Math.sin(a) * radius * 0.8, cy - Math.cos(a) * radius * 0.8 * squash, sub]);
              }
            }
            x += b.puff * (0.35 + r() * 0.55);
          }
          let d = `M-4 ${H + 4}`;
          for (let x = -4; x <= W + 4; x += 1.5) {
            let y = baseAt(x) + b.puff * 0.5 * squash;
            for (const [cx, cy, radius] of puffs) {
              const dx = x - cx;
              if (Math.abs(dx) < radius) y = Math.min(y, cy - Math.sqrt(radius * radius - dx * dx) * squash);
            }
            d += `L${f1(x)} ${f1(Math.max(y, ceiling))}`;
          }
          const grad = vGradient(ctx, `sea${bi}`, base - b.puff * squash * 1.5, base + b.puff * squash * 1.6, [0, 0.45, 1]);
          el('path', { d: d + `L${W + 4} ${H + 4}Z`, fill: grad.url }, ctx.layer);
          return { ...b, base, grad };
        });
      },
      render({ p }) {
        const { H } = layout;
        // Tops take the sunrise and sunset glow; everything hazes toward the
        // sky at the horizon with distance.
        const lit = mix(p.cloud[0], p.glow, p.glowA * 0.3);
        cone.stops[0].setAttribute('stop-color', mix(mix(p.mid, p.haze, 0.6), p.glow, p.glowA * 0.2));
        cone.stops[1].setAttribute('stop-color', mix(p.mid, p.haze, 0.75));
        for (const { base, haze, grad } of bands) {
          const sky = skyAt(p, base, H);
          [lit, mix(lit, p.cloud[1], 0.5), p.cloud[1]].forEach((c, i) => grad.stops[i].setAttribute('stop-color', mix(c, sky, haze)));
        }
      },
    };
  }

  // Brightness groups the low-poly ground's facets are sorted into, and the
  // dark tones of the near hill's facets.
  const FACET_LEVELS = 10, NEAR_TONES = 4;

  // ---- Observatory ----
  // A telescope dome after the ones on Hawaiʻi's summits: a round white
  // building ringed by a catwalk, carrying a dome that rises straight for a
  // short wall and then rounds over as a hemisphere. The closed shutter
  // stands proud of it as a broad band running up the front, a little right
  // of center, and over the top, its left side wall showing. Beside it a
  // small lattice tower holds a tank.
  //
  // Every curved surface is cut into flat panels — gores on the dome, ribs on
  // the walls — each shaded by how it faces the light, which gives the
  // buildings their roundness and matches the faceted ground. Geometry is
  // worked in 3D around each building's vertical axis (x right, y up, z
  // toward the viewer) and seen straight on, so the front half of every
  // surface of revolution is the half in view.
  //   x, base    the dome's axis and the ground under it
  //   R          the dome's radius
  //   tower      { x, base } for the tank tower
  // Returns render(p, light), light being a unit vector toward the light.
  function observatory(ctx, { x: cx, base, R, tower }) {
    const g = el('g', {}, ctx.layer);
    const panels = [];   // { el, n: unit normal, tone: 1 = as lit, less = darker }
    const norm = v => { const l = Math.hypot(...v) || 1; return v.map(c => c / l); };
    // Points are [x, y] from an origin on the ground: x right, y up.
    const pathOf = (ox, oy, pts) => 'M' + pts.map(([x, y]) => `${f1(ox + x)} ${f1(oy - y)}`).join('L') + 'Z';
    const panel = (ox, oy, pts, n, tone = 1) => {
      panels.push({ el: el('path', { d: pathOf(ox, oy, pts), 'stroke-width': 0.5, 'stroke-linejoin': 'round' }, g), n: norm(n), tone });
    };
    // A surface of revolution from its profile ([radius, height] pairs from
    // the bottom up): each band between profile points is cut into `cols`
    // panels across the front half, facing along the profile's slope.
    const revolve = (ox, oy, profile, cols, tone) => {
      for (let i = 0; i < profile.length - 1; i++) {
        const [r1, y1] = profile[i], [r2, y2] = profile[i + 1];
        const nr = y2 - y1, ny = r1 - r2;
        for (let j = 0; j < cols; j++) {
          const a = Math.PI * (j / cols - 0.5), b = Math.PI * ((j + 1) / cols - 0.5), m = (a + b) / 2;
          panel(ox, oy, [[r1 * Math.sin(a), y1], [r1 * Math.sin(b), y1], [r2 * Math.sin(b), y2], [r2 * Math.sin(a), y2]],
                [nr * Math.sin(m), ny, nr * Math.cos(m)], tone);
        }
      }
    };
    const arc = (r, y0, h, steps) => Array.from({ length: steps + 1 }, (_, i) => {
      const t = (i / steps) * Math.PI / 2;
      return [r * Math.cos(t), y0 + h * Math.sin(t)];
    });
    const lines = (ox, oy, polylines) => polylines.map(pts => 'M' + pts.map(([x, y]) => `${f1(ox + x)} ${f1(oy - y)}`).join('L')).join('');
    const stroked = (d, width) => el('path', { d, fill: 'none', 'stroke-width': width, 'stroke-linecap': 'round', 'vector-effect': 'non-scaling-stroke' }, g);

    // Heights up the building: the ribbed base, a recessed drum behind the
    // catwalk railing, the dome's straight wall, and its equator.
    const Rb = R * 0.94, baseH = R * 0.85, drumTop = baseH + R * 0.13, eq = drumTop + R * 0.5;
    const fronts = (r, step) => Array.from({ length: Math.floor(180 / step) - 1 }, (_, i) => r * Math.sin(((i + 1) * step - 90) * Math.PI / 180));

    // Base: ribbed wall with a door and louvered vents at its foot.
    revolve(cx, base, [[Rb, 0], [Rb, baseH]], 16);
    const ribs = stroked(lines(cx, base, fronts(Rb, 6).map(x => [[x, 0.02 * R], [x, baseH - 0.02 * R]])), 0.6);
    const detailPts = [[[-0.14 * R, 0], [0.04 * R, 0], [0.04 * R, 0.3 * R], [-0.14 * R, 0.3 * R]]];
    for (let i = 0; i < 3; i++) {
      const x0 = R * (0.3 + i * 0.19), x1 = x0 + R * 0.16;
      detailPts.push([[x0, 0], [x1, 0], [x1, 0.13 * R], [x0, 0.13 * R]]);
      panel(cx, base, [[x0 - 0.01 * R, 0.21 * R], [x1 + 0.01 * R, 0.21 * R], [x1 + 0.03 * R, 0.12 * R], [x0 + 0.01 * R, 0.12 * R]], [0, 0.6, 0.8]);
    }
    const detail = el('path', { d: detailPts.map(pts => pathOf(cx, base, pts)).join('') }, g);
    // Drum, and the catwalk around its foot with a railing.
    revolve(cx, base, [[Rb * 0.97, baseH], [Rb * 0.97, drumTop]], 12, 0.55);
    revolve(cx, base, [[R * 1.07, baseH - 0.04 * R], [R * 1.07, baseH + 0.01 * R]], 12, 0.8);
    const railing = stroked(lines(cx, base, [
      [[-1.05 * R, baseH + 0.12 * R], [1.05 * R, baseH + 0.12 * R]], [[-1.05 * R, baseH + 0.06 * R], [1.05 * R, baseH + 0.06 * R]],
      ...[-1.05 * R, ...fronts(1.05 * R, 15), 1.05 * R].map(x => [[x, baseH], [x, baseH + 0.12 * R]]),
    ]), 0.7);

    // Dome: 12 gores over its front half, in bands up the wall and around
    // the hemisphere, with seams along the gores and at the equator.
    const domeProfile = [[R, drumTop], [R, eq], ...arc(R, eq, R, 6).slice(1)];
    revolve(cx, base, domeProfile, 12);
    const gore = x => domeProfile.map(([r, y]) => [(r / R) * x, y]);
    const seams = stroked(lines(cx, base, [...fronts(R, 15).map(gore), [[-R, eq], [R, eq]]]), 0.8);

    // Shutter: a band of constant width 2w standing SHUTTER proud of the
    // dome, centered at longitude PHI. Worked in the band's own frame (x'
    // across it, z' out through its middle) and turned into view. `t` runs
    // up the band: -1 its foot on the wall, 0 the equator, 1 the top.
    const PHI = (16 * Math.PI) / 180, w = R * 0.36, SHUTTER = 1.07, foot = drumTop + R * 0.07;
    const turn = ([x, y, z]) => [x * Math.cos(PHI) + z * Math.sin(PHI), y, -x * Math.sin(PHI) + z * Math.cos(PHI)];
    const shell = (rad, u, t) => {
      const r = Math.sqrt(rad * rad - u * u);
      if (t < 0) return [u, eq + t * (eq - foot), r];
      const a = (t * Math.PI) / 2;
      return [u, eq + r * Math.sin(a), r * Math.cos(a)];
    };
    const ts = [-1, -0.5, 0, 0.15, 0.3, 0.45, 0.6, 0.72, 0.84, 0.93, 1], us = [-w, -w / 3, w / 3, w], Rs = R * SHUTTER;
    const flat = ([x, y]) => [x, y];
    // Its left side wall, between the dome's surface and the band's face.
    const side = [...ts.map(t => turn(shell(Rs, -w, t))), ...ts.slice().reverse().map(t => turn(shell(R, -w, t)))];
    panel(cx, base, side.map(flat), turn([-1, 0, 0]), 0.9);
    for (let i = 0; i < ts.length - 1; i++) {
      for (let j = 0; j < us.length - 1; j++) {
        const corners = [[us[j], ts[i]], [us[j + 1], ts[i]], [us[j + 1], ts[i + 1]], [us[j], ts[i + 1]]];
        const [mu, mt] = [(us[j] + us[j + 1]) / 2, (ts[i] + ts[i + 1]) / 2], mid = shell(Rs, mu, mt);
        panel(cx, base, corners.map(([u, t]) => flat(turn(shell(Rs, u, t)))), turn(mt < 0 ? [mid[0], 0, mid[2]] : [mid[0], mid[1] - eq, mid[2]]));
      }
    }
    const along = u => ts.map(t => flat(turn(shell(Rs, u, t))));
    const shutterSeams = stroked(lines(cx, base, [along(-w / 3), along(w / 3), us.map(u => flat(turn(shell(Rs, u, 0))))]), 0.8);

    // Tank tower: three lattice legs narrowing upward, braced by rungs and
    // crossed struts, with a round tank on a domed cap at the top.
    const { x: tx, base: tb } = tower, th = R * 0.62, bw = R * 0.2, topW = R * 0.07;
    const legX = (k, y) => lerp(bw, topW, y / th) * k;
    const struts = [-1, 0, 1].map(k => [[legX(k, 0), 0], [legX(k, th), th]]);
    for (let l = 0; l < 3; l++) {
      const y0 = (th * l) / 3, y1 = (th * (l + 1)) / 3;
      struts.push([[legX(-1, y1), y1], [legX(1, y1), y1]], [[legX(-1, y0), y0], [legX(0, y1), y1]], [[legX(0, y0), y0], [legX(1, y1), y1]],
                  [[legX(1, y0), y0], [legX(0, y1), y1]], [[legX(0, y0), y0], [legX(-1, y1), y1]]);
    }
    const mast = stroked(lines(tx, tb, struts), 1);
    const tankR = R * 0.13;
    revolve(tx, tb, [[tankR, th], [tankR, th + R * 0.1], ...arc(tankR, th + R * 0.1, R * 0.11, 3).slice(1)], 6);

    return (p, light) => {
      // Lit faces take the paint's own color warmed by a low sun, faces
      // turned away the sky's cool shade; at night the paint itself is
      // near black, so the whole observatory sinks into the dark.
      const lit = mix(p.dome, p.glow, p.glowA * 0.35), shade = mix(mix(p.dome, p.sky[1], 0.45), '#000000', 0.2);
      for (const { el: e, n, tone } of panels) {
        const facing = Math.max(0, n[0] * light[0] + n[1] * light[1] + n[2] * light[2]);
        const c = mix(mix(shade, lit, 0.15 + 0.85 * facing), '#000000', 1 - tone);
        e.setAttribute('fill', c);
        e.setAttribute('stroke', c);
      }
      const dark = mix(p.dome, '#10121a', 0.7), seam = mix(p.dome, '#10121a', 0.3);
      detail.setAttribute('fill', dark);
      for (const [path, opacity] of [[ribs, 0.25], [seams, 0.45], [shutterSeams, 0.45], [railing, 0.8]]) {
        setAttrs(path, { stroke: seam, 'stroke-opacity': opacity });
      }
      mast.setAttribute('stroke', mix(p.dome, p.land, 0.2));
    };
  }

  // ---- Summit ----
  // The bare summit in the lower quarter: the main slope climbing from the
  // left to a plateau on the right,
  // a darker near slope in the bottom-left corner, a road winding down, and
  // the observatory on the plateau. Everything is measured from the right
  // edge, so the plateau and dome stay put as the window widens.
  function summit() {
    let layout, grads, facets, paintObservatory;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, H, n, horizon } = layout;
        const rough = fbm(871, 4);
        const top = H * 0.78, low = H * 0.93;              // plateau height and where the slope meets the left
        const plateau = lerp(120, 380, n), slopeLen = 800;
        const crest = x => {
          const s = clamp01((W - plateau - x) / slopeLen);
          return lerp(top, low, smooth(s) ** 1.1) + (rough((W - x) / 40) - 0.5) * 6;
        };
        grads = {
          slope: vGradient(ctx, 'slope', top - 10, H),
          near: vGradient(ctx, 'near', H * 0.9, H),
        };

        // Main slope.
        d = `M-4 ${H + 4}`;
        for (let x = -4; x <= W + 4; x += 2) d += `L${x} ${f1(crest(x))}`;
        el('path', { d: d + `L${W + 4} ${H + 4}Z`, fill: grads.slope.url }, ctx.layer);

        // Low-poly ground: the slope broken into a fine, subtle triangle mesh
        // over a bumpy height field, in perspective: rows crowd together and
        // points sit close farther away, spreading out toward the viewer.
        // Farther up the slope more and more triangles are left out, so the
        // mesh dissolves into the plain slope well before the observatory.
        // Rows with different point counts are stitched together along both
        // rows. Each triangle is shaded by how it faces the light, worked out
        // for light from the left and from the right, with its contrast
        // fading with distance, and sorted into FACET_LEVELS brightness
        // groups; render() colors the groups and blends the two sides as the
        // light crosses the sky.
        //
        // The mesh is fixed to the right edge like the slope: rows sit at
        // fixed heights (clipped to the slope's shape), points are counted
        // from the right edge, and every point's jitter and every triangle's
        // drop is seeded by its row and column. A resize only adds or removes
        // triangles at the left; the rest keep their shape and fate.
        const bumps = fbm(893, 3), heightAt = (xr, y) => bumps(xr / 90 + y / 57) * 40 + bumps(xr / 31 - y / 23 + 50) * 12;
        // Shares of the way from the plateau down to the bottom: where the
        // first scattered triangles appear, and where every triangle would be
        // kept — past the bottom edge, so some drop out even right in front of
        // the viewer.
        const rows = 18, grid = [], [meshFrom, meshSolid] = [0.05, 1.6];
        for (let k = 0; k <= rows; k++) {
          const u = (k / rows) ** 1.5, spacing = lerp(6, 24, u), inner = k > 0 && k < rows, row = [];
          const rowY = lerp(top, H + 10, lerp(meshFrom, 1, u));
          // Point c sits c·spacing in from the right edge (xr), until past the left.
          for (let c = 0; ; c++) {
            const r = rng(itemSeed(897, k * 10000 + c));
            const xr = -20 + c * spacing + (inner && c > 0 ? (r() - 0.5) * spacing * 0.6 : 0);
            const y = rowY + (inner ? (r() - 0.5) * 10 * u : 0);
            row.push({ x: W - xr, y, z: heightAt(xr, y), c });
            if (xr >= W + 20) break;
          }
          grid.push(row.reverse());   // ascending x for stitching
        }
        const LIGHTS = { left: [-0.7, -0.45, 0.55], right: [0.7, -0.45, 0.55] };
        const buckets = { left: [], right: [] };
        for (const side in buckets) for (let l = 0; l < FACET_LEVELS; l++) buckets[side].push([]);
        const shade = (tri, [lx, ly, lz], nearness) => {
          // Plane z = a·x + b·y + c through the triangle; its normal is (−a, −b, 1).
          const [[x1, y1, z1], [x2, y2, z2], [x3, y3, z3]] = tri;
          const det = (x2 - x1) * (y3 - y1) - (x3 - x1) * (y2 - y1) || 1e-6;
          const a = ((z2 - z1) * (y3 - y1) - (z3 - z1) * (y2 - y1)) / det, b = ((x2 - x1) * (z3 - z1) - (x3 - x1) * (z2 - z1)) / det;
          const dot = (-a * lx - b * ly + lz) / Math.hypot(a, b, 1) / Math.hypot(lx, ly, lz);
          const level = 0.5 + (dot - 0.55) * 0.95 * lerp(0.3, 0.55, clamp01((nearness - meshFrom) / (1 - meshFrom)));
          return Math.min(FACET_LEVELS - 1, Math.max(0, Math.floor(level * FACET_LEVELS)));
        };
        // `id` names a triangle by its row and its points' columns from the
        // right, so its keep-or-drop draw never depends on the window width.
        const addTri = (points, id) => {
          const tri = points.map(({ x, y, z }) => [x, y, z]);
          const nearness = clamp01((tri.reduce((sum, p) => sum + p[1], 0) / 3 - top) / (H - top));
          // A straight ramp spreads the thinning evenly over the whole slope.
          const keep = clamp01((nearness - meshFrom) / (meshSolid - meshFrom));
          if (rng(itemSeed(899, id))() > keep) return;
          for (const side in buckets) buckets[side][shade(tri, LIGHTS[side], nearness)].push(tri.map(([x, y]) => [x, y]));
        };
        for (let k = 0; k < rows; k++) {
          const A = grid[k], B = grid[k + 1];
          for (let i = 0, j = 0; i < A.length - 1 || j < B.length - 1;) {
            if (j >= B.length - 1 || (i < A.length - 1 && A[i + 1].x <= B[j + 1].x)) {
              addTri([A[i], A[i + 1], B[j]], (k * 2000 + A[i + 1].c) * 2000 + B[j].c);
              i++;
            } else {
              addTri([A[i], B[j + 1], B[j]], ((k * 2000 + A[i].c) * 2000 + B[j + 1].c) * 2 + 1);
              j++;
            }
          }
        }
        // Light from the right underneath, light from the left over it at the
        // blend render() sets; each facet also stroked in its own color so
        // hairline seams between neighbours don't show.
        // Clipped to the slope, since rows sit at fixed heights while the
        // slope's edge falls away to the left.
        const clip = el('clipPath', { id: ctx.id('slope-clip') }, ctx.defs);
        d = `M-4 ${H + 4}`;
        for (let x = -4; x <= W + 4; x += 2) d += `L${x} ${f1(crest(x))}`;
        el('path', { d: d + `L${W + 4} ${H + 4}Z` }, clip);
        const mesh = el('g', { 'clip-path': `url(#${ctx.id('slope-clip')})` }, ctx.layer);
        facets = {};
        for (const side of ['right', 'left']) {
          const g = el('g', {}, mesh);
          facets[side] = { g, paths: buckets[side].map(list => el('path', { d: silhouette(list), 'stroke-width': 0.6, 'stroke-linejoin': 'round' }, g)) };
        }
        // Distance haze over the facets: strongest at the crest, gone toward
        // the viewer, so the far ground softens into the distant land color.
        grads.facetHaze = vGradient(ctx, 'facet-haze', top - 10, lerp(top, H, 0.55));
        d = `M-4 ${H + 4}`;
        for (let x = -4; x <= W + 4; x += 2) d += `L${x} ${f1(crest(x))}`;
        el('path', { d: d + `L${W + 4} ${H + 4}Z`, fill: grads.facetHaze.url }, ctx.layer);

        // Road: comes up from the bottom just right of the dark near mound,
        // bends left beyond it and curves away behind it out of the left
        // edge, with a faint dashed center line on its near part. Its bends
        // stay low and close in height, so the U-turn lies flat on the ground
        // seen at an angle, and its width follows distance (height on screen)
        // rather than length along it. It is drawn before the mound, which
        // hides it as it passes behind. Every bend stays on the slope.
        // The mound and the road around it keep fixed shapes, measured from
        // the mound's right end (`anchor`), which sits at 45% of the width but
        // never more than MOUND units in: a resize slides them, never
        // stretches them; a narrow strip shows less of them.
        const MOUND = 340, domeX = W - lerp(70, 250, n), anchor = Math.min(W * 0.45, MOUND);
        const onSlope = (x, y) => [x, Math.max(y, crest(x) + 8)];
        // It comes up well clear of the hill's right foot before arcing over
        // and behind it.
        const way = [[anchor + 95, H + 12], onSlope(anchor + 88, lerp(top, H, 0.73)), onSlope(anchor + 15, lerp(top, H, 0.62)),
                     onSlope(anchor - 140, lerp(top, H, 0.64)), onSlope(anchor - 320, lerp(top, H, 0.69))];
        const catmull = (p0, p1, p2, p3, t) => p1.map((_, k) => 0.5 * ((2 * p1[k]) + (-p0[k] + p2[k]) * t
          + (2 * p0[k] - 5 * p1[k] + 4 * p2[k] - p3[k]) * t * t + (-p0[k] + 3 * p1[k] - 3 * p2[k] + p3[k]) * t * t * t));
        const knots = [way[0], ...way, way[way.length - 1]], road = [];
        for (let seg = 0; seg < way.length - 1; seg++) {
          for (let i = 0; i < 12; i++) road.push(catmull(knots[seg], knots[seg + 1], knots[seg + 2], knots[seg + 3], i / 12));
        }
        road.push(way[way.length - 1]);
        const roadW = y => lerp(1.5, 22, clamp01((y - top) / (H - top)) ** 2.2);
        const sides = road.map(([x, y], i) => {
          const [x0, y0] = road[Math.max(0, i - 1)], [x1, y1] = road[Math.min(road.length - 1, i + 1)];
          const len = Math.hypot(x1 - x0, y1 - y0) || 1, w = roadW(y), nx = -(y1 - y0) / len, ny = (x1 - x0) / len;
          return [[x - nx * w, y - ny * w], [x + nx * w, y + ny * w]];
        });
        const roadEl = el('path', { d: silhouette([[...sides.map(s => s[0]), ...sides.map(s => s[1]).reverse()]]) }, ctx.layer);
        const line = pts => 'M' + pts.map(([x, y]) => `${f1(x)} ${f1(y)}`).join('L');
        const centerEl = el('path', { d: line(road.slice(0, Math.floor(road.length * 0.6))), fill: 'none', 'stroke-width': 1, 'stroke-opacity': 0.2,
          'vector-effect': 'non-scaling-stroke', 'stroke-dasharray': '6 7' }, ctx.layer);

        // Darker near hill in the bottom-left corner, in front of the road: a
        // rounded hill with a ragged, faceted ridgeline of short straight
        // segments, its face split into a few large triangles in NEAR_TONES
        // dark tones. Measured back from its right end (`anchor`) with its
        // own seeds, so a resize only slides it.
        const hillAt = fromEnd => {
          const u = Math.max(-1, Math.min(1, (fromEnd - MOUND * 0.5) / (MOUND * 0.65)));
          return H + 12 - 110 * Math.cos((u * Math.PI) / 2) ** 0.9;
        };
        const hillRows = [];
        for (let k = 0; k <= 3; k++) {
          const row = [];
          for (let i = 0, fromEnd = -30; fromEnd <= MOUND * 1.15 + 28; i++, fromEnd += 28) {
            const r = rng(itemSeed(901, k * 1000 + i)), edge = k === 0;
            const x = anchor - fromEnd + (i ? (r() - 0.5) * 12 : 0), ridge = hillAt(anchor - x) + (edge ? (r() - 0.5) * 12 : 0);
            row.push([x, lerp(ridge, H + 12, k / 3) + (k > 0 && k < 3 ? (r() - 0.5) * 14 : 0)]);
          }
          hillRows.push(row);
        }
        el('path', { d: silhouette([[...hillRows[0], [hillRows[0][hillRows[0].length - 1][0], H + 12], [hillRows[0][0][0], H + 12]]]), fill: grads.near.url }, ctx.layer);
        const tones = Array.from({ length: NEAR_TONES }, () => []);
        for (let k = 0; k < 3; k++) {
          for (let i = 0; i < hillRows[k].length - 1; i++) {
            const [a, b, c, e] = [hillRows[k][i], hillRows[k][i + 1], hillRows[k + 1][i], hillRows[k + 1][i + 1]];
            [[a, b, e], [a, e, c]].forEach((tri, half) => {
              const r = rng(itemSeed(903, (k * 1000 + i) * 2 + half));
              tones[Math.min(NEAR_TONES - 1, Math.floor(r() * NEAR_TONES))].push(tri);
            });
          }
        }
        grads.hillFacets = tones.map(list => el('path', { d: silhouette(list), 'stroke-width': 0.6, 'stroke-linejoin': 'round' }, ctx.layer));

        const dw = lerp(80, 150, n), tx = domeX + dw * 0.78;
        paintObservatory = observatory(ctx, { x: domeX, base: crest(domeX) + 3, R: dw * 0.45, tower: { x: tx, base: crest(tx) + 2 } });
        grads.road = roadEl;
        grads.center = centerEl;
      },
      render({ p, sun, moon }) {
        const land = (k, glow) => mix(mix(p.land, p.mid, k), p.glow, p.glowA * glow);
        grads.slope.stops[0].setAttribute('stop-color', land(0.35, 0.22));
        grads.slope.stops[1].setAttribute('stop-color', mix(p.land, '#000000', 0.25));
        grads.near.stops[0].setAttribute('stop-color', mix(p.land, '#000000', 0.3));
        grads.near.stops[1].setAttribute('stop-color', mix(p.land, '#000000', 0.45));
        // The near hill's facets: a few close dark tones, so its face reads as
        // ragged without drawing attention.
        grads.hillFacets.forEach((path, i) => {
          const c = mix(p.land, '#000000', lerp(0.26, 0.44, i / (NEAR_TONES - 1)));
          path.setAttribute('fill', c);
          path.setAttribute('stroke', c);
        });
        // Road: the slope's own brown at about its lightness, drained toward gray.
        grads.road.setAttribute('fill', desaturate(mix(p.land, p.mid, 0.5), 0.6));
        grads.center.setAttribute('stroke', mix(p.dome, p.land, 0.7));
        // Where the light comes from: -1 far left to 1 far right, from the sun
        // by day and the moon by night. Each body's pull fades to nothing as
        // it rises or sets, so the handoff between them passes through
        // flat, directionless twilight instead of jumping across the sky.
        const sideOf = body => body.up ? ((body.x - layout.W / 2) / (layout.W / 2)) * body.edge : 0;
        const side = sideOf(sun) + sideOf(moon);
        // How much of the light falls from the left: 1 with the light far
        // left, ½ with it overhead, 0 far right.
        const fromLeft = smooth(clamp01(0.5 - side * 1.25));
        // Facets run from shadowed rock to faces catching the light, warmed by
        // a low sun; at night the contrast drops to a faint moonlit relief.
        const contrast = lerp(1, 0.35, p.stars);
        const rockDark = mix(p.land, '#000000', 0.35), rockLit = mix(mix(p.land, p.mid, 0.9), p.glow, p.glowA * 0.35);
        for (const side of ['left', 'right']) {
          facets[side].paths.forEach((path, l) => {
            const c = mix(rockDark, rockLit, 0.5 + (l / (FACET_LEVELS - 1) - 0.5) * contrast);
            path.setAttribute('fill', c);
            path.setAttribute('stroke', c);
          });
        }
        const far = mix(mix(p.land, p.haze, 0.35), p.glow, p.glowA * 0.2);
        setAttrs(grads.facetHaze.stops[0], { 'stop-color': far, 'stop-opacity': 0.55 });
        setAttrs(grads.facetHaze.stops[1], { 'stop-color': far, 'stop-opacity': 0 });
        facets.left.g.setAttribute('opacity', fromLeft.toFixed(3));

        // The observatory's light: from the side `side` gives, higher with a
        // higher sun, and always partly from the front so its face reads.
        const lift = sun.up ? 0.35 + 0.5 * sun.alt : 0.35, len = Math.hypot(side * 1.4, lift, 0.6);
        paintObservatory(p, [(side * 1.4) / len, lift / len, 0.6 / len]);
      },
    };
  }

  WP.registerScene('mauna-loa', {
    title: 'Mauna Loa',
    // Near the tropics the pole sits just below the horizon, so stars rise
    // steeply; high and dry above the clouds, the sky is pristine.
    sky: { latitude: 19.5, clarity: 1 },
    palette: PALETTE,
    layout: ({ n }) => ({
      horizon: lerp(680, 650, n),  // the far edge of the cloud sea; the summit sits below it
      s: lerp(0.5, 1, n),
    }),
    components: () => [
      C.sky(),
      C.stars(),
      // The band climbs steeply out of the horizon left of center, as it
      // does from the tropics.
      C.milkyWay({ start: [0.18, 10], end: [0.52, -0.15] }),
      C.airglow(),
      C.horizonGlow(),
      C.meteors({ times: [21.4, 22.6, 23.9, 1.2, 2.5, 3.6, 4.5] }),
      C.contrails({ times: [8.4, 12.8, 16.2] }),
      cloudSea(),
      summit(),
    ],
  });
})();
