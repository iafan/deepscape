// Sky gradient, the horizon glow on the side the (unseen) sun is on, and
// the night airglow of pristine skies.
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

  // Airglow: the faint light of the upper air itself, only seen in a
  // pristine night sky (see `skyClarity`) — a warm amber band hugging the
  // horizon that cools through a trace of green as it fades up the sky. It
  // sits over the stars and Milky Way, warming the band where it meets the
  // horizon. [share of the way from the horizon to the top, color, opacity]
  const AIRGLOW = [[0, '#ff9848', 0.42], [0.06, '#f07a5a', 0.24], [0.16, '#a06a7a', 0.1], [0.3, '#3a8a7a', 0.05], [0.5, '#3a8a7a', 0]];
  WP.components.airglow = () => {
    let group;
    return {
      build(ctx) {
        const { W, horizon } = ctx.layout;
        group = null;
        if (!WP.util.skyClarity(ctx.layout).pristine) return;
        const grad = el('linearGradient', { id: ctx.id('air'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: horizon, x2: 0, y2: 0 }, ctx.defs);
        for (const [offset, color, opacity] of AIRGLOW) el('stop', { offset, 'stop-color': color, 'stop-opacity': opacity }, grad);
        group = el('rect', { fill: `url(#${ctx.id('air')})`, width: W, height: horizon + 10 }, ctx.layer);
      },
      render({ p, layout }) {
        if (group) group.setAttribute('opacity', (p.stars * WP.util.skyClarity(layout).pristine).toFixed(3));
      },
    };
  };
})();
