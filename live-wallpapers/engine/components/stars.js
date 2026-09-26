// Night sky that wheels through the night: stars thinning toward the top so
// the upper sky stays calm behind UI, shown as the palette's `stars` (0 by
// day, 1 at night) allows. How the sky turns depends on where the scene is
// (see `skyPole`).
(() => {
  const WP = window.Wallpaper;
  const { el, rng } = WP.util;

  // The sky turns at a third of the real 15° an hour: fast enough to watch
  // stars rise and set over a few hours, slow enough that the star field
  // covering a night's turn stays a manageable size.
  const DEG_PER_HOUR = 5;
  // Hours either side of midnight the turning sky must stay covered for.
  const NIGHT_HOURS = 7;
  // How many scene units one degree of sky spans above the horizon: the sky
  // above the horizon covers about 55° of view.
  const unitsPerDegree = ({ horizon }) => horizon / 55;

  // The sky's turn at hour h, from the scene's `layout.sky` { latitude,
  // facing }. Facing south, the stars wheel clockwise around the south
  // celestial pole, which sits `latitude` degrees below the horizon — rising
  // on the left (east), setting on the right (west); the nearer the equator,
  // the nearer the pole and the steeper stars rise. Facing north, they wheel
  // counterclockwise around the north pole, `latitude` degrees up the sky.
  // `skyPole` gives the pole (cx, cy) and turning direction; `skyAngle` the
  // angle at hour h, counted from midnight so the night runs through small
  // angles either side of zero.
  function skyPole(layout) {
    const { W, horizon, sky: { latitude, facing } } = layout;
    const north = facing === 'north', offset = latitude * unitsPerDegree(layout);
    return { cx: W / 2, cy: north ? horizon - offset : horizon + offset, sign: north ? -1 : 1 };
  }
  WP.util.skyAngle = (layout, h) => {
    const fromMidnight = ((h + 12) % 24) - 12;
    return fromMidnight * DEG_PER_HOUR * skyPole(layout).sign;
  };
  // The SVG transform that turns a star-field group to hour h.
  WP.util.skyTransform = (layout, h) => {
    const { cx, cy } = skyPole(layout);
    return `rotate(${WP.util.skyAngle(layout, h).toFixed(3)} ${cx.toFixed(1)} ${cy.toFixed(1)})`;
  };

  // The part of the sky that passes through the view during the night, as
  // seen from the pole: radii [rMin, rMax] and angles [from, to] (0 = up,
  // clockwise). Anything a star field draws there stays covered as it turns.
  WP.util.skyReach = layout => {
    const { W, horizon } = layout, { cx, cy } = skyPole(layout);
    const corners = [[0, 0], [W, 0], [0, horizon], [W, horizon]];
    const rMax = Math.max(...corners.map(([x, y]) => Math.hypot(x - cx, y - cy)));
    const inside = cy >= 0 && cy <= horizon;
    if (inside) return { rMin: 0, rMax, from: -Math.PI, to: Math.PI };
    const nearest = cy < 0 ? -cy : cy - horizon;   // the pole sits above or below the middle of the sky
    const angles = corners.map(([x, y]) => Math.atan2(x - cx, cy - y));
    const sweep = (NIGHT_HOURS * DEG_PER_HOUR * Math.PI) / 180;
    return { rMin: nearest, rMax, from: Math.min(...angles) - sweep, to: Math.max(...angles) + sweep };
  };

  // How clear the scene's night sky is (`layout.sky.clarity`, 0–1) decides
  // what shows: every star has a brightness, most of them faint as in the
  // real sky, and only those above `faintest` show, slightly dimmed by `dim`;
  // the Milky Way appears only in clear skies (`milkyWay`, 0–1). Past 0.8 the
  // sky turns `pristine` (0–1), as from a high mountaintop: stars crowd in
  // right up to the top of the sky, tinted and with the brightest haloed, the
  // Milky Way runs bright and high with dark dust lanes, and airglow warms
  // the horizon.
  WP.util.skyClarity = ({ sky: { clarity } }) => ({
    faintest: (1 - clarity) * 0.9,
    dim: 0.7 + 0.3 * clarity,
    milkyWay: WP.util.smooth(Math.min(1, Math.max(0, (clarity - 0.45) / 0.45))),
    pristine: WP.util.smooth(Math.min(1, Math.max(0, (clarity - 0.8) / 0.2))),
  });

  // Star dots gathered into one path per brightness step and fill color, so
  // even a pristine sky's thousands of stars stay a handful of elements to
  // turn. `add` takes a brightness (0–1) and an index into `fills`; `size`
  // and `opacity` give a step's dot radius and opacity from its brightness.
  // Used by the stars here and the Milky Way's star dust.
  WP.util.starDots = ({ steps = 10, fills = ['#ffffff'], size, opacity }) => {
    const paths = Array.from({ length: steps }, () => fills.map(() => ''));
    const mid = step => (step + 0.5) / steps;
    return {
      add(x, y, brightness, fill = 0) {
        const step = Math.min(steps - 1, Math.floor(brightness * steps)), r = size(mid(step)).toFixed(2);
        paths[step][fill] += `M${(x - r).toFixed(1)} ${y.toFixed(1)}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0`;
      },
      draw(parent) {
        paths.forEach((row, step) => row.forEach((d, fill) => {
          if (d) el('path', { d, fill: fills[fill], opacity: opacity(mid(step)).toFixed(2) }, parent);
        }));
      },
    };
  };

  // In a pristine sky stars take the blue-white, white and warm star colors.
  const TINTS = ['#c8d8ff', '#ffffff', '#ffdcae'];

  //   perWidth, min  how many stars a perfectly clear sky shows (per unit of
  //                  width, and at least); the scene's clarity shows fewer
  WP.components.stars = ({ seed = 7, perWidth = 900 / 1600, min = 220 } = {}) => {
    let layer, wheel, layout;
    return {
      build(ctx) {
        layer = ctx.layer;
        layout = ctx.layout;
        const { W, horizon: Y0 } = layout;
        const r = rng(seed);
        // Stars fill the part of the sky that turns through the view during
        // the night, at the density a perfectly clear sky would have, keeping
        // only those bright enough for the scene's clarity. The thinning
        // toward the top is a mask fixed to the screen, so stars fade as they
        // wheel up into the upper sky.
        const density = Math.max(min, perWidth * W) / (W * Y0 * 0.85);
        const { rMin, rMax, from, to } = WP.util.skyReach(layout);
        const { cx, cy } = skyPole(layout);
        const { faintest, dim, pristine } = WP.util.skyClarity(layout);
        // The top of the mask stays partly open in a pristine sky, so the
        // stars carry on all the way up.
        const top = Math.round(pristine * 0.75 * 255).toString(16).padStart(2, '0');
        const fade = el('linearGradient', { id: ctx.id('fade'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: (Y0 * 0.2).toFixed(1), x2: 0, y2: (Y0 * 0.65).toFixed(1) }, ctx.defs);
        el('stop', { offset: 0, 'stop-color': `#${top}${top}${top}` }, fade);
        el('stop', { offset: 1, 'stop-color': '#ffffff' }, fade);
        const mask = el('mask', { id: ctx.id('mask'), maskUnits: 'userSpaceOnUse', x: 0, y: 0, width: W, height: Y0 }, ctx.defs);
        el('rect', { width: W, height: Y0, fill: `url(#${ctx.id('fade')})` }, mask);
        layer.setAttribute('mask', `url(#${ctx.id('mask')})`);
        wheel = el('g', {}, layer);
        // The brightest stars of a pristine sky get a soft halo.
        const halo = el('radialGradient', { id: ctx.id('halo') }, ctx.defs);
        el('stop', { offset: 0, 'stop-color': '#ffffff', 'stop-opacity': 0.55 }, halo);
        el('stop', { offset: 0.25, 'stop-color': '#dfe8ff', 'stop-opacity': 0.18 }, halo);
        el('stop', { offset: 1, 'stop-color': '#dfe8ff', 'stop-opacity': 0 }, halo);
        const dots = WP.util.starDots({
          fills: pristine ? TINTS.map(t => WP.util.mix('#ffffff', t, pristine)) : ['#ffffff'],
          size: b => 0.45 + b * (0.45 + 0.3 * pristine),
          opacity: b => (0.15 + b * 0.85) * dim,
        });
        const halos = [];
        const count = Math.round(density * (1 + 1.5 * pristine) * 0.5 * (to - from) * (rMax * rMax - rMin * rMin));
        for (let i = 0; i < count; i++) {
          const radius = Math.sqrt(rMin * rMin + r() * (rMax * rMax - rMin * rMin)), a = from + r() * (to - from);
          const brightness = r() ** 2;
          if (brightness < faintest) continue;
          // Mostly white, a fifth blue-white, a few warm.
          const tint = pristine ? (t => (t < 0.2 ? 0 : t < 0.88 ? 1 : 2))(r()) : 0;
          const x = cx + Math.sin(a) * radius, y = cy - Math.cos(a) * radius;
          dots.add(x, y, brightness, tint);
          if (pristine && brightness > 0.97) halos.push([x, y, 3 + ((brightness - 0.97) / 0.03) * 4]);
        }
        dots.draw(wheel);
        for (const [x, y, rad] of halos) {
          el('circle', { cx: x.toFixed(1), cy: y.toFixed(1), r: rad.toFixed(1), fill: `url(#${ctx.id('halo')})`, opacity: pristine.toFixed(2) }, wheel);
        }
      },
      render({ p, h }) {
        layer.setAttribute('opacity', p.stars.toFixed(3));
        wheel.setAttribute('transform', WP.util.skyTransform(layout, h));
      },
    };
  };
})();
