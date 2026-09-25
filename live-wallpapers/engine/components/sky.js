// Sky gradient and the horizon glow on the side the (unseen) sun is on.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs } = WP.util;

  // Vertical gradient through the palette's `sky` [top, middle, horizon].
  WP.components.sky = () => {
    let stops;
    return {
      build({ layout: { W, H }, defs, layer, id }) {
        const grad = el('linearGradient', { id: id('sky'), x1: 0, y1: 0, x2: 0, y2: 1 }, defs);
        stops = [0, 0.55, 1].map(offset => el('stop', { offset }, grad));
        el('rect', { fill: `url(#${id('sky')})`, width: W, height: H }, layer);
      },
      render({ p }) {
        stops.forEach((s, i) => s.setAttribute('stop-color', p.sky[i]));
      },
    };
  };

  // Wide, flattened glow along the horizon, centered under the sun, in the
  // palette's `glow` color at `glowA` strength.
  WP.components.horizonGlow = () => {
    let grad, stops, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        grad = el('radialGradient', { id: ctx.id('glow'), gradientUnits: 'userSpaceOnUse' }, ctx.defs);
        stops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 1, 'stop-opacity': 0 }, grad)];
        el('rect', { fill: `url(#${ctx.id('glow')})`, width: layout.W, height: layout.horizon }, ctx.layer);
      },
      render({ p, sun }) {
        const { W, horizon: Y0 } = layout, gx = sun.x;
        setAttrs(grad, { cx: gx, cy: Y0, r: Math.max(W, 700),
          gradientTransform: `translate(${gx} ${Y0}) scale(1 0.4) translate(${-gx} ${-Y0})` });
        setAttrs(stops[0], { 'stop-color': p.glow, 'stop-opacity': (p.glowA * 0.7).toFixed(3) });
        stops[1].setAttribute('stop-color', p.glow);
      },
    };
  };
})();
