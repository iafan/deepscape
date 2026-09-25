// Sky gradient and the horizon glow on the side the (unseen) sun is on.
(() => {
  const WP = window.Wallpaper;
  const { el, setAttrs, clamp01, mix } = WP.util;

  // Stops of the `sky` gradient: palette `sky` top, middle and horizon colors.
  const SKY_STOPS = [0, 0.55, 1];

  // The sky's color at height y, matching the `sky` gradient, for blending
  // distant land or fog toward whatever sky sits behind it.
  WP.util.skyAt = (p, y, H) => {
    const t = clamp01(y / H);
    return t < SKY_STOPS[1] ? mix(p.sky[0], p.sky[1], t / SKY_STOPS[1]) : mix(p.sky[1], p.sky[2], (t - SKY_STOPS[1]) / (1 - SKY_STOPS[1]));
  };

  // Vertical gradient through the palette's `sky` [top, middle, horizon].
  WP.components.sky = () => {
    let stops;
    return {
      build({ layout: { W, H }, defs, layer, id }) {
        const grad = el('linearGradient', { id: id('sky'), x1: 0, y1: 0, x2: 0, y2: 1 }, defs);
        stops = SKY_STOPS.map(offset => el('stop', { offset }, grad));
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
