// Stars that thin out toward the top so the upper sky stays calm behind UI,
// shown as the palette's `stars` (0 by day, 1 at night) allows.
(() => {
  const WP = window.Wallpaper;
  const { el, rng, clamp01 } = WP.util;

  WP.components.stars = ({ seed = 7, perWidth = 180 / 1600, min = 40 } = {}) => {
    let layer;
    return {
      build(ctx) {
        layer = ctx.layer;
        const { W, horizon: Y0 } = ctx.layout;
        layer.setAttribute('fill', '#ffffff');
        const r = rng(seed);
        for (let i = 0, count = Math.round(Math.max(min, perWidth * W)); i < count; i++) {
          const y = Y0 * (0.15 + 0.85 * r() ** 0.8), x = r() * W;
          const fade = clamp01((y - Y0 * 0.2) / (Y0 * 0.45));
          el('circle', { cx: x.toFixed(1), cy: y.toFixed(1), r: (0.5 + r() * 0.4).toFixed(2), opacity: ((0.1 + r() ** 1.5 * 0.9) * fade).toFixed(2) }, layer);
        }
      },
      render({ p }) {
        layer.setAttribute('opacity', p.stars.toFixed(3));
      },
    };
  };
})();
