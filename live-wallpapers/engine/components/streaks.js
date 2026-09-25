// Things streaking across the sky: contrails by day, meteors by night.
(() => {
  const WP = window.Wallpaper;
  const { el, rng, lerp, smooth, clamp01, mix } = WP.util;

  // A streak is a thin tapered wedge from a transparent tail to its head, filled
  // with its own gradient laid along it.
  function makeStreak(defs, parent, id) {
    const grad = el('linearGradient', { id, gradientUnits: 'userSpaceOnUse' }, defs);
    const stops = [el('stop', { offset: 0, 'stop-opacity': 0 }, grad), el('stop', { offset: 1 }, grad)];
    return { path: el('path', { fill: `url(#${id})` }, parent), grad, stops };
  }
  function drawStreak(st, [tx, ty], [hx, hy], tailW, headW, color, opacity) {
    const len = Math.hypot(hx - tx, hy - ty) || 1;
    const nx = -(hy - ty) / len, ny = (hx - tx) / len;
    const f = v => v.toFixed(1);
    st.path.setAttribute('d', `M${f(tx + nx * tailW)} ${f(ty + ny * tailW)}L${f(hx + nx * headW)} ${f(hy + ny * headW)}` +
                              `L${f(hx - nx * headW)} ${f(hy - ny * headW)}L${f(tx - nx * tailW)} ${f(ty - ny * tailW)}Z`);
    for (const [k, v] of Object.entries({ x1: tx, y1: ty, x2: hx, y2: hy })) st.grad.setAttribute(k, v.toFixed(1));
    st.stops.forEach(s => s.setAttribute('stop-color', color));
    st.stops[1].setAttribute('stop-opacity', opacity.toFixed(3));
    st.path.setAttribute('visibility', opacity > 0.001 ? 'visible' : 'hidden');
  }
  const hideStreak = st => st.path.setAttribute('visibility', 'hidden');

  // Contrails: daytime flights crossing the lower sky at a shallow angle, one
  // per start hour in `times`. Each trail grows behind its plane over `dur`
  // hours, then spreads and dissipates over `fade` hours. `from`/`to` are
  // [fraction of width, height above horizon]; `len` is how much of the path
  // the trail covers behind the plane. Tinted by the palette's `cloud` color.
  WP.components.contrails = ({ times, seed = 100 }) => {
    const flights = times.map((start, i) => {
      const r = rng(seed + i * 17); r(); r();
      const ltr = r() < 0.5;
      return { start, dur: 0.8 + r() * 0.4, fade: 0.5, len: 0.35 + r() * 0.25,
               from: [ltr ? -0.1 : 1.1, 110 + r() * 150], to: [ltr ? 1.1 : -0.1, 110 + r() * 150] };
    });
    let streaks, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        streaks = flights.map((_, i) => makeStreak(ctx.defs, ctx.layer, ctx.id(`flight${i}`)));
      },
      render({ h, p }) {
        const { W, horizon: Y0 } = layout;
        // Contrails catch the same light as the clouds; only by day.
        const daylight = 1 - p.stars;
        const trailColor = mix(p.cloud[0], '#ffffff', 0.3);
        flights.forEach((f, i) => {
          const e = h - f.start;
          if (e < 0 || e > f.dur + f.fade || daylight <= 0) return hideStreak(streaks[i]);
          const u = clamp01(e / f.dur), spread = clamp01((e - f.dur) / f.fade);
          const at = t => [lerp(f.from[0], f.to[0], t) * W, Y0 - lerp(f.from[1], f.to[1], t)];
          const opacity = 0.28 * daylight * smooth(clamp01(e / 0.08)) * (1 - smooth(spread));
          // Nearly even width with only a slight spread behind: a trail that tapers to
          // a point at the plane reads like a comet tail and seems to fly backwards,
          // so the fade from bright (plane) to clear (tail) carries the direction.
          drawStreak(streaks[i], at(Math.max(0, u - f.len)), at(u), 0.9 + spread * 2, 0.7 + spread, trailColor, opacity);
        });
      },
    };
  };

  // Meteors: night streaks, one per start hour in `times`, that fly in from one
  // side edge over `dur` hours and cross until they leave the other edge or sink
  // below the horizon (hidden by whatever the scene paints over it). `y` is the
  // entry height as a share of the horizon height (the middle of the sky, clear
  // of the top), `angle` the descent, `dir` +1 for left-to-right. On a wide
  // screen the angle flattens so it crosses most of the sky before sinking.
  WP.components.meteors = ({ times, seed = 300 }) => {
    const meteors = times.map((start, i) => {
      const r = rng(seed + i * 23); r(); r();
      return { start, dur: 0.2, y: 0.4 + r() * 0.2, angle: (18 + r() * 22) * Math.PI / 180,
               dir: r() < 0.5 ? -1 : 1, len: 90 + r() * 70 };
    });
    let streaks, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        streaks = meteors.map((_, i) => makeStreak(ctx.defs, ctx.layer, ctx.id(`meteor${i}`)));
      },
      render({ h, p }) {
        const { W, horizon: Y0 } = layout;
        meteors.forEach((m, i) => {
          const e = ((h - m.start) % 24 + 24) % 24;
          if (e > m.dur || p.stars <= 0) return hideStreak(streaks[i]);
          const t = e / m.dur, y0 = Y0 * m.y;
          const angle = Math.min(m.angle, Math.atan((Y0 - y0) / (0.8 * W)));
          const cos = Math.cos(angle), sin = Math.sin(angle);
          const travel = Math.min((W + m.len * cos) / cos, (Y0 + 10 - y0) / sin + m.len);
          const s = t * travel;
          const head = [m.dir > 0 ? cos * s : W - cos * s, y0 + sin * s];
          const tail = [head[0] - m.dir * cos * m.len, head[1] - sin * m.len];
          const envelope = smooth(clamp01(t / 0.08)) * smooth(clamp01((1 - t) / 0.08));
          drawStreak(streaks[i], tail, head, 0.1, 0.5, '#ffffff', 0.18 * p.stars * envelope);
        });
      },
    };
  };
})();
