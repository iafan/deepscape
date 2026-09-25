// Close-up foreground, in front of everything: the dark rolling ground the
// viewer stands on and a few big pieces (trees, rocks) around the edges, so
// the scene is seen past them.
(() => {
  const WP = window.Wallpaper;
  const { el, lerp, fbm, rng, mix } = WP.util;

  //   items   pieces, drawn in order (so farther ones first), each with
  //           side    'left' or 'right': the edge `at` counts from
  //           at      distance in from that edge as [narrow, wide]; negative
  //                   puts the piece's anchor off-screen
  //           size    nominal size, scaled by `scale`
  //           lift    stands the piece back from the viewer, raising its base
  //                   (scaled with the size)
  //           shade   how far its color is pushed toward black
  //           seed    its own random seed, so its shape never depends on the
  //                   window or other pieces
  //           color   optional palette → base color for this piece
  //   draw    (item, x, base, size, rand) => path for one piece
  //   scale   piece size multiplier as [narrow, wide]; pieces keep their
  //           exact shape, so a resize grows or slides them without reshaping
  //   sink    how far below the ground line pieces stand
  //   ground  { seed, depth: [narrow, wide] height of the ground strip,
  //           roll: [[wavelength, amplitude], …] of its uneven top, shade,
  //           optional color }
  //   color   palette → the base color pieces and ground are darkened from,
  //           unless they set their own (default the nearest land)
  WP.components.foreground = ({ items, draw, scale = [1, 1], sink = 0, ground, color = p => p.land }) => {
    let shaded;
    return {
      build({ layout: { W, H, n }, layer }) {
        shaded = [];
        const noise = fbm(ground.seed, 4);
        const top = H - lerp(ground.depth[0], ground.depth[1], n);
        const groundY = x => ground.roll.reduce((y, [wavelength, amp]) => y + (noise(x / wavelength) - 0.5) * amp, top);
        const k = lerp(scale[0], scale[1], n);
        for (const item of items) {
          const inset = lerp(item.at[0], item.at[1], n), x = item.side === 'left' ? inset : W - inset;
          const base = groundY(x) + sink - (item.lift || 0) * k;
          shaded.push([el('path', { d: draw(item, x, base, item.size * k, rng(item.seed)) }, layer), item.shade, item.color || color]);
        }
        let d = `M-4 ${H + 4}`;
        for (let x = -4; x <= W + 4; x += 2) d += `L${x} ${groundY(x).toFixed(1)}`;
        shaded.push([el('path', { d: d + `L${W + 4} ${H + 4}Z` }, layer), ground.shade, ground.color || color]);
      },
      render({ p }) {
        shaded.forEach(([path, shade, base]) => path.setAttribute('fill', mix(base(p), '#000000', shade)));
      },
    };
  };
})();
