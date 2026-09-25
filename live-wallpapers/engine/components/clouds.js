// Low clouds drifting right to left at fixed altitudes, tinted by the
// palette's `cloud` [top, bottom] colors.
(() => {
  const WP = window.Wallpaper;
  const { el, rng } = WP.util;

  // Flat-bottomed cloud: a row of rounded bumps over a thin base with tapered
  // tails, centered on x = 0 with the base on y = 0 so scaling grows it in place
  // without lifting it. Everything about the outline — bump count, widths,
  // roundness, how high each valley between bumps sits, tail lengths — is drawn
  // from the seed, so each cloud has its own silhouette. Returns the path and
  // its horizontal extents at scale 1.
  function cloudShape(seed) {
    const r = rng(seed);
    r(); r(); // small seeds start with near-zero draws; skip them so shapes differ
    const bumps = 1 + Math.floor(r() * 5);
    const widths = Array.from({ length: bumps }, () => 24 + r() * 76);
    const total = widths.reduce((a, b) => a + b, 0), half = total / 2;
    const tailL = 5 + r() * 90, tailR = 5 + r() * 90;
    // Bump endpoints, right to left: the ends sit on the base, inner valleys are
    // lifted by a random amount so neighbouring bumps stack into one crown.
    const f = v => v.toFixed(1);
    let x = half, d = `M${f(-half - tailL)} 0H${f(half + tailR)}Q${f(half + tailR * 0.4)} -2 ${f(half)} -3`;
    for (let i = bumps - 1; i >= 0; i--) {
      const w = widths[i];
      x -= w;
      const y = i === 0 ? -3 : -(2 + r() * 30);
      const rx = (w / 2) * (1 + r() * 0.5), ry = rx * (0.55 + r() * 0.55);
      d += `A${f(rx)} ${f(ry)} 0 0 0 ${f(x)} ${f(y)}`;
    }
    d += `Q${f(-half - tailL * 0.4)} -1 ${f(-half - tailL)} 0Z`;
    return { d, left: half + tailL, right: half + tailR };
  }

  // Each cloud: `laps` is a whole number of crossings per day so 24:00 matches
  // 0:00 without a jump; `phase` staggers them; `above` is the height over the
  // horizon; `size` the base scale (times the layout's detail scale `s`);
  // `seed` picks the shape; `opacity` keeps overlaps reading as layered rather
  // than merged.
  WP.components.clouds = ({ clouds }) => {
    const specs = clouds.map(c => ({ ...c, shape: cloudShape(c.seed) }));
    let stops, els, layout;
    return {
      build(ctx) {
        layout = ctx.layout;
        const grad = el('linearGradient', { id: ctx.id('cloud'), x1: 0, y1: 0, x2: 0, y2: 1 }, ctx.defs);
        stops = [el('stop', { offset: 0 }, grad), el('stop', { offset: 1 }, grad)];
        ctx.layer.setAttribute('fill', `url(#${ctx.id('cloud')})`);
        els = specs.map(c => el('path', { d: c.shape.d, opacity: c.opacity }, ctx.layer));
      },
      render({ p, day }) {
        const { W, horizon: Y0, s } = layout;
        stops.forEach((st, i) => st.setAttribute('stop-color', p.cloud[i]));
        // Each cloud's size breathes on slow waves with whole-day periods, and it
        // re-enters on the right only once fully off the left edge.
        const TAU = Math.PI * 2;
        specs.forEach((c, i) => {
          const k = c.size * s * (0.8 + 0.25 * Math.sin(TAU * (2 * day + c.phase)) + 0.12 * Math.sin(TAU * (5 * day + c.phase * 3)));
          const y = Y0 - c.above;
          const span = W + (c.shape.left + c.shape.right) * k;
          const x = W + c.shape.left * k - ((c.phase + c.laps * day) % 1) * span;
          els[i].setAttribute('transform', `translate(${x.toFixed(1)} ${y.toFixed(1)}) scale(${k.toFixed(3)})`);
        });
      },
    };
  };
})();
