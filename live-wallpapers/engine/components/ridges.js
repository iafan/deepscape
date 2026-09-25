// Layered land: ridgelines receding into haze, each ending in a stepped cliff
// at the water, with optional sea stacks, surf and rim light from the low sun
// or the moon. Colors come from the palette's `land` (nearest), `mid` and
// `haze` (farthest), plus `sky`, `glow` and `stars` for surf and rim light.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, rng, fbm, lerp, smooth, clamp01, mix, sliverPath, rockPath } = WP.util;

  // A ridgeline that climbs to its summit, then falls toward a stepped cliff at
  // `tipX`. Noise is sampled by distance from the tip, so a ridge keeps its
  // shape at any window width and only its inland end gets trimmed.
  function ridge({ water, h, len, tipX, pk, r0, shelf: shelfBase, seed, rough, bushes = 0, wavelength = len / 3.2, ridged = false, texture = 0.08 }) {
    const big = fbm(seed, 3), fine = fbm(seed + 7, 4), rand = rng(seed * 13);
    const cliffW = lerp(28, 60, rand());
    const shelf = shelfBase + (rand() - 0.5) * 0.1;
    const env = u => u < pk
      ? lerp(r0, 1, smooth(u / pk))
      : lerp(1, shelf, smooth((u - pk) / (1 - pk)));
    const pts = [];
    const cliffX = tipX - cliffW;
    for (let x = -4; x <= cliffX; x += 1.5) {
      const d = tipX - x;                   // distance inland from the tip
      const u = clamp01(1 - d / len);
      // Large noise adds secondary peaks and saddles (folded into sharp crests
      // when ridged); fine noise roughens the edge; bushes add a scrubby
      // silhouette to the nearest land.
      const b = big(d / wavelength);
      const bumps = ((ridged ? 1 - Math.abs(2 * b - 1) : b) - 0.5) * rough * 2 * Math.min(1, (1 - u) * 4 + 0.3);
      const scrub = (fine(d / 6) - 0.5) * (4 + bushes * 6);
      pts.push([x, water - h * env(u) * (1 + bumps * 0.6) + scrub - (fine(d / 40) - 0.5) * h * texture]);
    }
    // Cliff face: a few jittered steps down to the water instead of one straight drop.
    const [cx, cy] = pts[pts.length - 1];
    for (let i = 1; i <= CLIFF_STEPS; i++) {
      const t = i / CLIFF_STEPS;
      pts.push([lerp(cx, tipX, t) + (rand() - 0.5) * 6, lerp(cy, water, t ** 0.8) + (i < CLIFF_STEPS ? (rand() - 0.5) * 8 : 0)]);
    }
    return pts;
  }
  const CLIFF_STEPS = 4;
  const ridgeYAt = (pts, x) => {
    for (let i = 1; i < pts.length; i++) if (pts[i][0] >= x) return pts[i][1];
    return pts[pts.length - 1][1];
  };
  const polyline = pts => 'M' + pts.map(([x, y]) => `${x.toFixed(1)} ${y.toFixed(1)}`).join('L');

  const RIM_STOPS = 9;

  // The sky's color at height y, matching the `sky` component's gradient
  // (palette `sky` top/middle/horizon at 0, 0.55 and 1 of the height).
  function skyAt(p, y, H) {
    const t = clamp01(y / H);
    return t < 0.55 ? mix(p.sky[0], p.sky[1], t / 0.55) : mix(p.sky[1], p.sky[2], (t - 0.55) / 0.45);
  }

  // `layers(layout)` returns the layers far to near, in scene units:
  //   depth   0 = nearest, 1 = lost in haze; sets color, rim and surf strength
  //   water   waterline below the horizon (the layer closes along it)
  //   h, len  summit height, and how far inland the ridge runs from its tip
  //   pk, r0  where along it (0 = inland end, 1 = tip) the summit sits, and
  //           the height at the inland end
  //   shelf   cliff-top height as a share of `h` (high = flat terrace)
  //   seed, rough, bushes   shape noise; bushes give a scrubby silhouette
  //   wavelength  spacing of peaks and saddles in units (default len / 3.2);
  //           set it on long ranges so a narrow window still shows peaks
  //   ridged  fold the peak noise into sharp alpine crests
  //   texture fine unevenness along the crest as a share of `h` (default
  //           0.08); near 0 for flat ground
  //   reflect opacity of the layer's mirror image in the water below it
  //   rocks   sea stacks standing off the tip, each with its own surf
  //   foam    surf along the base of the tip (default true)
  //   rim     rim light strength; by default it fades from 1 on the nearest
  //           of the layers that don't set it to 0.3 on the farthest
  //   side    'left' (default) or 'right': which edge the land comes in from.
  //           A right-side layer is built exactly like a left one and drawn
  //           mirrored, so its tip and every coordinate below count from the
  //           right edge.
  // `fade` lets distant layers dissolve into the sky: a layer's colors blend
  // toward the sky by fade × depth², so the nearest keep their own color and
  // the farthest nearly match the sky behind them, like atmospheric haze
  // (default 0: no blending). Each end of a layer's gradient blends toward
  // the sky color at its own height (see `skyAt`), so a ridge standing high
  // against deep blue turns blue rather than taking the pale horizon tint. Layers stay opaque, so nothing
  // behind them (a contrail, a far layer) shows through.
  // `tipX(spec, layout)` places each layer's tip, measured from its side.
  // `decorate(args)` adds scene-specific details on a layer (args: spec, group,
  // pts, yAt, tipX, water, rand, layout), in the same side-relative frame; they
  // share the layer's gradient.
  WP.components.ridges = ({ layers, tipX: placeTip, decorate, fade = 0 }) => {
    let rims, landStops, foamGroups, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const { W, horizon: Y0 } = layout;
        landStops = [];
        foamGroups = [];

        // One rim-light gradient per side: gradients in user space live in
        // the mirrored layer's coordinates, so right-side layers need their
        // light centered at the mirrored position.
        rims = {};
        const rimFor = side => rims[side] || (rims[side] = (() => {
          const grad = el('radialGradient', { id: ctx.id(`rim-${side}`), gradientUnits: 'userSpaceOnUse' }, ctx.defs);
          return { grad, id: ctx.id(`rim-${side}`), stops: Array.from({ length: RIM_STOPS }, (_, i) => el('stop', { offset: i / (RIM_STOPS - 1) }, grad)) };
        })());

        const specs = layers(layout);
        const rimDepths = specs.filter(s => s.rim == null).map(s => s.depth);
        const nearD = Math.min(...rimDepths), farD = Math.max(...rimDepths);

        specs.forEach((spec, i) => {
          const side = spec.side || 'left';
          const container = side === 'right' ? el('g', { transform: `translate(${W} 0) scale(-1 1)` }, ctx.layer) : ctx.layer;
          const water = Y0 + spec.water;
          const tipX = placeTip(spec, layout);
          const pts = ridge({ ...spec, water, tipX });

          // Each layer gets its own gradient: ridge in the layer's color, base
          // fading into haze like valley mist. It spans the layer's
          // ridge-to-waterline band in scene units, so everything standing on
          // the layer (trees, sea stacks) shades continuously with the ground;
          // a per-shape bounding-box gradient would restart on each piece.
          const gid = ctx.id(`land${i}`), top = Math.min(...pts.map(p => p[1]));
          const grad = el('linearGradient', { id: gid, gradientUnits: 'userSpaceOnUse', x1: 0, y1: top, x2: 0, y2: water }, ctx.defs);
          landStops.push({ depth: spec.depth, ys: [top, water], stops: [el('stop', { offset: 0 }, grad), el('stop', { offset: 1 }, grad)] });

          // Mirror image in still water: the silhouette flipped about the
          // waterline with a flipped copy of the gradient, so the reflected
          // ridge top sits deepest. Drawn in the layer's slot so nearer layers
          // cover it.
          if (spec.reflect) {
            const rid = ctx.id(`reflect${i}`);
            const rgrad = el('linearGradient', { id: rid, gradientUnits: 'userSpaceOnUse', x1: 0, y1: 2 * water - top, x2: 0, y2: water }, ctx.defs);
            landStops.push({ depth: spec.depth, ys: [2 * water - top, water], stops: [el('stop', { offset: 0 }, rgrad), el('stop', { offset: 1 }, rgrad)] });
            const mirrored = pts.map(([x, y]) => [x, 2 * water - y]);
            el('path', { d: polyline(mirrored) + `L-4 ${water}Z`, fill: `url(#${rid})`, opacity: spec.reflect }, container);
          }

          const group = el('g', { fill: `url(#${gid})` }, container);
          el('path', { d: polyline(pts) + `L-4 ${water}Z` }, group);

          // Rim light traces the ridge top only, not the cliff face.
          el('path', { d: polyline(pts.slice(0, -CLIFF_STEPS)),
                       fill: 'none', stroke: `url(#${rimFor(side).id})`, 'stroke-width': lerp(0.5, 0.9, 1 - spec.depth), 'stroke-linejoin': 'round',
                       opacity: spec.rim ?? lerp(1, 0.3, (spec.depth - nearD) / (farD - nearD)) }, group);

          // Surf sits in the layer's own slot in the stack, so nearer layers
          // cover it; it thins and fades with distance like everything else.
          const near = 1 - spec.depth;
          const foam = el('g', {}, container);
          foamGroups.push({ g: foam, strength: lerp(0.25, 1, near) });
          const surf = lerp(0.8, 3.2, near);

          const rand = rng(spec.seed * 31);
          if (spec.rocks) {
            let x = tipX + 6;
            for (let k = 0; k < spec.rocks; k++) {
              const w = (14 + rand() * 20) * (1 - k * 0.25), h = w * lerp(0.9, 1.6, rand());
              el('path', { d: rockPath(x, water + 1 + k, w, h, rand) }, group);
              el('path', { d: sliverPath(x - 4, x + w + 4, water + 1 + k, surf * 0.8) }, foam);
              x += w + 4 + rand() * 14;
            }
          }
          if (decorate) decorate({ spec, group, pts, yAt: x => ridgeYAt(pts, x), tipX, water, rand, layout });
          if (spec.foam !== false) {
            el('path', { d: sliverPath(tipX - lerp(24, 60, near), tipX + lerp(4, 10, near), water, surf) }, foam);
          }
        });
      },
      render({ p, sun, moon }) {
        const { W, horizon: Y0 } = layout;
        landStops.forEach(({ depth: d, ys, stops }) => {
          const c = d < 0.5 ? mix(p.land, p.mid, d / 0.5) : mix(p.mid, p.haze, (d - 0.5) / 0.5);
          const toSky = (color, y) => (fade ? mix(color, skyAt(p, y, layout.H), fade * d * d) : color);
          stops[0].setAttribute('stop-color', toSky(c, ys[0]));
          stops[1].setAttribute('stop-color', toSky(mix(c, p.haze, 0.12 + d * 0.3), ys[1]));
        });

        const foamColor = mix(p.sky[2], '#ffffff', 0.5), foamLight = 0.4 + (1 - p.stars) * 0.4;
        foamGroups.forEach(({ g, strength }) => setAttrs(g, { fill: foamColor, opacity: (foamLight * strength).toFixed(3) }));

        // Rim light comes from whichever source is stronger: the sun while it is
        // low (both golden hours — at sunrise it backlights ridges from behind),
        // or the moon through the night. Each fades in and out with its rise and
        // set. The radial falloff is centered a little above the horizon where
        // the light sits, so only ridges facing it catch a hint that tapers away
        // in every direction, reaching the nearer layers even in a narrow strip.
        const sunRim = sun.up ? sun.edge * (1 - sun.alt) ** 4 : 0;
        const moonRim = moon.up ? moon.edge * p.stars : 0;
        const bySun = sunRim >= moonRim;
        const rimColor = bySun ? mix(p.glow, '#ffe0b0', 0.3) : '#dfe6ff';
        const rimPeak = bySun ? sunRim * 0.5 : moonRim * 0.4;
        const rimX = bySun ? sun.x : moon.x;
        for (const [side, rim] of Object.entries(rims)) {
          setAttrs(rim.grad, { cx: (side === 'right' ? W - rimX : rimX).toFixed(1), cy: Y0 - 120, r: Math.max(W * 0.4, 380) });
          rim.stops.forEach((stop, i) => {
            const o = i / (RIM_STOPS - 1);
            setAttrs(stop, { 'stop-color': rimColor, 'stop-opacity': (rimPeak * Math.exp(-((o * 2.2) ** 2))).toFixed(3) });
          });
        }
      },
    };
  };
})();
