// Open water from the horizon down: the palette's `ocean` [horizon, near]
// gradient, tapered wave marks, and the light paths the (unseen) sun and moon
// cast on it.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, rng, mix, sliverPath } = WP.util;

  WP.components.water = ({ seed = 11 } = {}) => {
    let stops, waves, sunPath, moonPath;
    return {
      build(ctx) {
        const { W, H, horizon: Y0 } = ctx.layout;
        const r = rng(seed);
        const grad = el('linearGradient', { id: ctx.id('ocean'), x1: 0, y1: 0, x2: 0, y2: 1 }, ctx.defs);
        stops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 1 }, grad)];
        el('rect', { fill: `url(#${ctx.id('ocean')})`, y: Y0, width: W, height: H - Y0 }, ctx.layer);

        // Wave marks get longer and thicker toward the viewer.
        waves = el('g', {}, ctx.layer);
        for (let y = Y0 + 5; y < H; y += 3 + (y - Y0) * 0.035) {
          const count = Math.max(1, Math.round((4 + r() * 6) * W / 1600 + r()));
          for (let j = 0; j < count; j++) {
            const len = (8 + r() * 30) * (0.4 + (y - Y0) / 200);
            const x = r() * W;
            el('path', { d: sliverPath(x, x + len, y, 0.5 + (y - Y0) / 420) }, waves);
          }
        }

        // Light paths: a column of glints centered on x = 0 that render() slides
        // under the sun or moon. They widen and scatter toward the viewer and
        // fade into the foreground.
        [sunPath, moonPath] = [0.35, 0.18].map(spread => {
          const g = el('g', {}, ctx.layer);
          for (let y = Y0 + 2; y < H; y += 2.5 + (y - Y0) * 0.025) {
            const w = (10 + (y - Y0) * spread) * (0.4 + r() * 0.8);
            const dx = (r() - 0.5) * (y - Y0) * spread * 0.8;
            el('path', { d: sliverPath(dx - w / 2, dx + w / 2, y, 0.6 + (y - Y0) / 380),
                         opacity: (1 - (y - Y0) / (H - Y0 + 80)).toFixed(2) }, g);
          }
          return g;
        });
      },
      render({ p, sun, moon }) {
        stops[0].setAttribute('stop-color', mix(p.ocean[0], p.sky[2], 0.25));
        stops[1].setAttribute('stop-color', p.ocean[1]);
        setAttrs(waves, { fill: mix(p.ocean[0], p.sky[2], 0.6), opacity: 0.25 });
        // Sun glints are brightest when the sun is low, and dim to a faint sheen at noon.
        setAttrs(sunPath, { transform: `translate(${sun.x.toFixed(1)} 0)`, fill: mix(p.glow, '#fff8e0', 0.4),
          opacity: sun.up ? ((0.15 + 0.6 * (1 - sun.alt)) * sun.edge).toFixed(3) : 0 });
        setAttrs(moonPath, { transform: `translate(${moon.x.toFixed(1)} 0)`, fill: '#dfe6ff',
          opacity: moon.up ? (0.35 * p.stars * moon.edge).toFixed(3) : 0 });
      },
    };
  };
})();
