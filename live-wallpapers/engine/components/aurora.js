// Aurora: curtains of light hanging in the night sky, their lower edges
// folding like draped cloth and their rays climbing from green into faint
// red and violet. Each curtain keeps its own hours, so the display builds
// through the evening, peaks around midnight and fades toward dawn; as it
// goes each curtain drifts sideways, stretches taller as it brightens and
// flickers. Night only (the palette's `stars`).
(() => {
  const WP = window.Wallpaper;
  const { el, lerp, smooth, clamp01, noise1D, fbm } = WP.util;
  const f1 = v => v.toFixed(1);

  // Colors as RGB: the green of the curtain's body, the red and violet its
  // rays fade into high up, and the pink fringe of a bright lower edge.
  const GREEN = [96, 255, 164], RED = [206, 72, 160], FRINGE = [255, 116, 196];
  // Curtains are drawn once onto a canvas at 1/SCALE resolution and placed
  // as images, which move and fade for nothing on every render (see
  // `milkyWay`, which does the same for its glow). The rays come from smooth
  // noise and the upscaling softens them further, so they need no blur.
  const SCALE = 3;
  // Supersampling near the lower edge (see `drawCurtain`): SUB samples a
  // side, at offsets SUB_AT within a pixel, for pixels within EDGE units of
  // the edge.
  const SUB = 3, SUB_AT = [-SCALE / 3, 0, SCALE / 3], EDGE = 18;
  // How many units the light takes to fade out below a curtain's lower edge.
  const EDGE_FADE = 9;

  // How active a curtain is at hour h (0–1), from its `active` [on, peak,
  // off] hours: rising from `on` to full at `peak` and gone by `off`. Hours
  // past midnight count on from 24, so a night never wraps.
  const clock = h => (h < 12 ? h + 24 : h);
  const activity = ([on, peak, off], h) => {
    const t = clock(h);
    return t < peak ? smooth(clamp01((t - on) / (peak - on))) : 1 - smooth(clamp01((t - peak) / (off - peak)));
  };

  // One curtain's light, drawn into a canvas; returns the image's placement.
  //   base      height of the lower edge above the horizon, in the middle
  //   height    how far the rays climb above the lower edge
  //   folds     how far the lower edge swings up and down, and `wavelength`
  //             the length of a fold
  //   rays      spacing of the vertical rays
  //   tilt      rise of the lower edge per unit to the right
  //   span      [from, to] share of the width the curtain hangs across,
  //             fading out beyond
  //   fringe    strength of the pink lower edge (0 = none)
  //   margin    extra width either side, for the curtain's drift
  function drawCurtain(c, { W, horizon }, margin) {
    const edge = fbm(c.seed, 3), rays = noise1D(c.seed + 1), patches = fbm(c.seed + 2, 2), tall = noise1D(c.seed + 3);
    const lower = x => horizon - c.base - c.tilt * (x - W / 2) + (edge((x - W / 2) / c.wavelength) - 0.5) * c.folds * 2;
    const [from, to] = c.span || [-0.3, 1.3], fadeW = W * 0.18;
    const x0 = -margin, x1 = W + margin;
    let top = Infinity, bottom = -Infinity;
    for (let x = x0; x <= x1; x += 10) {
      const y = lower(x);
      top = Math.min(top, y - c.height * 1.4);
      bottom = Math.max(bottom, y + EDGE_FADE * 4.5);
    }
    const w = Math.ceil((x1 - x0) / SCALE), h = Math.ceil((bottom - top) / SCALE);
    const R = new Float32Array(w * h), G = new Float32Array(w * h), B = new Float32Array(w * h), A = new Float32Array(w * h);
    for (let i = 0; i < w; i++) {
      const x = x0 + (i + 0.5) * SCALE, yb = lower(x);
      // Where a fold turns, the curtain is seen edge-on through more of its
      // light, so steep stretches of the lower edge shine brighter.
      const steep = Math.min(1, Math.abs(lower(x + 3) - lower(x - 3)) / 6);
      const across = smooth(clamp01((x - from * W) / fadeW)) * smooth(clamp01((to * W - x) / fadeW));
      const bright = across * (0.4 + 0.6 * patches((x - W / 2) / 280)) * (1 + 1.3 * steep);
      const ray = 0.2 + 0.8 * rays(x / c.rays) ** 2, len = c.height * (0.5 + 0.8 * tall(x / (c.rays * 1.7)));
      if (bright <= 0.001) continue;
      // The lower edge is far sharper than a pixel, so pixels near it
      // average SUB × SUB samples: the edge's own height a third of a pixel
      // either side, and three heights within the pixel. Without it the
      // folding edge shows as a staircase of whole pixels.
      const edges = SUB_AT.map(d => lower(x + d)), deepest = Math.max(...edges);
      // Adds the light at `above` units over the lower edge, by `weight`, to
      // the green, red and fringe totals.
      let aG, aR, aF;
      const sample = (above, weight) => {
        const v = above / len;
        // A lower edge melting away over EDGE_FADE units, a bright band just
        // above it, then the rays fading upward: green low, red and violet
        // at their tops.
        const body = above < 0 ? Math.exp(above / EDGE_FADE) : Math.exp(-v * 2) * (1 + 0.9 * Math.exp(-above / 7));
        const striped = lerp(1, ray, clamp01(v * 2.5));
        aG += weight * bright * body * striped * Math.exp(-Math.max(0, v) * 0.8);
        if (v > 0.35) aR += weight * bright * ray * 0.32 * smooth(clamp01((v - 0.35) / 0.45)) * Math.exp(-Math.max(0, v - 0.9) * 2.5);
        if (c.fringe && above < 25) aF += weight * c.fringe * bright * Math.exp(-Math.abs(above + 3) / 5) * 0.6;
      };
      // Start where the rays have all but faded out, 2.6 ray lengths up.
      for (let j = Math.max(0, Math.floor((yb - len * 2.6 - top) / SCALE)); j < h; j++) {
        const y = top + (j + 0.5) * SCALE;
        if (deepest - y < -EDGE_FADE * 4.2) break;
        aG = aR = aF = 0;
        if (Math.abs(yb - y) < EDGE) {
          for (const e of edges) for (const d of SUB_AT) sample(e - y - d, 1 / (SUB * SUB));
        } else sample(yb - y, 1);
        const k = i + j * w;
        R[k] += GREEN[0] * aG + RED[0] * aR + FRINGE[0] * aF;
        G[k] += GREEN[1] * aG + RED[1] * aR + FRINGE[1] * aF;
        B[k] += GREEN[2] * aG + RED[2] * aR + FRINGE[2] * aF;
        A[k] += aG + aR + aF;
      }
    }
    // Colors add up premultiplied by their light; divide it back out.
    const canvas = document.createElement('canvas'), g2d = canvas.getContext('2d');
    canvas.width = w;
    canvas.height = h;
    const img = g2d.createImageData(w, h), px = img.data;
    for (let k = 0; k < w * h; k++) {
      if (A[k] <= 0) continue;
      px[k * 4] = R[k] / A[k];
      px[k * 4 + 1] = G[k] / A[k];
      px[k * 4 + 2] = B[k] / A[k];
      px[k * 4 + 3] = Math.min(1, A[k]) * 255;
    }
    g2d.putImageData(img, 0, 0);
    return { href: canvas.toDataURL('image/png'), x: x0, y: top, width: w * SCALE, height: h * SCALE, edgeY: horizon - c.base };
  }

  // `curtains`: the curtains back to front, each with the shape fields of
  // `drawCurtain` plus
  //   active    [on, peak, off] hours (see `activity`)
  //   strength  its brightness at full activity
  //   drift     sideways drift in units per hour, 0 at its peak
  //   seed      its own random seed
  // The component's `glow(h)` is how bright the whole display is at hour h
  // (0–1, before night visibility), for scenes lighting the land with it.
  WP.components.aurora = ({ curtains }) => {
    let parts, wash;
    const flicker = curtains.map(c => noise1D(c.seed + 5));
    const levels = h => curtains.map((c, i) => activity(c.active, h) * c.strength * (0.75 + 0.25 * flicker[i](h * 9)));
    return {
      glow: h => Math.min(1, levels(h).reduce((a, b) => a + b, 0)),
      build(ctx) {
        const { layout } = ctx, { W, horizon } = layout;
        // A faint green wash over the lower sky, the display's light
        // scattered in the air beneath it.
        const grad = el('linearGradient', { id: ctx.id('wash'), gradientUnits: 'userSpaceOnUse', x1: 0, y1: f1(horizon), x2: 0, y2: f1(horizon - 520) }, ctx.defs);
        [[0, 0.16], [0.4, 0.06], [1, 0]].forEach(([offset, o]) => el('stop', { offset, 'stop-color': '#4ce0a0', 'stop-opacity': o }, grad));
        wash = el('rect', { width: W, height: horizon + 10, fill: `url(#${ctx.id('wash')})` }, ctx.layer);
        parts = curtains.map(c => {
          const margin = Math.abs(c.drift) * 5 + 40, img = drawCurtain(c, layout, margin);
          const g = el('g', {}, ctx.layer);
          el('image', { href: img.href, x: f1(img.x), y: f1(img.y), width: img.width, height: img.height, preserveAspectRatio: 'none' }, g);
          return { c, g, edgeY: img.edgeY };
        });
      },
      render({ p, h }) {
        const lv = levels(h);
        wash.setAttribute('opacity', (Math.min(1, lv.reduce((a, b) => a + b, 0)) * p.stars).toFixed(3));
        parts.forEach(({ c, g, edgeY }, i) => {
          const o = lv[i] * p.stars;
          g.setAttribute('visibility', o > 0.002 ? 'visible' : 'hidden');
          if (o <= 0.002) return;
          // Drift through the curtain's hours, and stretch taller as it brightens.
          const t = Math.min(c.active[2], Math.max(c.active[0], clock(h)));
          const dx = c.drift * (t - c.active[1]), stretch = lerp(0.7, 1.1, activity(c.active, h));
          g.setAttribute('opacity', Math.min(1, o).toFixed(3));
          g.setAttribute('transform', `translate(${f1(dx)} ${f1(edgeY)}) scale(1 ${stretch.toFixed(3)}) translate(0 ${f1(-edgeY)})`);
        });
      },
    };
  };
})();
