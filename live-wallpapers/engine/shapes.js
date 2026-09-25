// Shape-building helpers shared by scenes: polygons merged into one
// silhouette, thin leaves and fibers, and scattering items along a ridge.
// Added to `Wallpaper.util`.
(() => {
  const WP = window.Wallpaper;
  const { rng, fbm } = WP.util;

  const f1 = v => v.toFixed(1);

  // One closed subpath through the points.
  const subpath = pts => 'M' + pts.map(([x, y]) => `${f1(x)} ${f1(y)}`).join('L') + 'Z';

  // Winds a polygon clockwise on screen, so every piece of a merged silhouette
  // adds to the fill under the nonzero rule instead of cutting a hole where it
  // overlaps another.
  function clockwise(pts) {
    let area = 0;
    pts.forEach(([x1, y1], i) => { const [x2, y2] = pts[(i + 1) % pts.length]; area += x1 * y2 - x2 * y1; });
    return area >= 0 ? pts : pts.slice().reverse();
  }

  // Merges polygons into one path's worth of subpaths that fill as a union.
  const silhouette = pieces => pieces.map(p => subpath(clockwise(p))).join('');

  // Directions are angles from straight up (0), clockwise, so a point `len`
  // along angle `a` from (x, y) is (x + sin a · len, y − cos a · len).
  const along = (x, y, a, len) => [x + Math.sin(a) * len, y - Math.cos(a) * len];

  // A single thin leaf or fiber from (x, y) along angle `a`, `w` wide at the
  // base and bending by `curl` radians toward its tip.
  function needle(x, y, a, len, w, curl) {
    const px = Math.cos(a) * w, py = Math.sin(a) * w;
    const [mx, my] = along(x, y, a + curl * 0.5, len * 0.55), [tx, ty] = along(x, y, a + curl, len);
    return [[x - px, y - py], [mx - px * 0.45, my - py * 0.45], [tx, ty], [mx + px * 0.45, my + py * 0.45], [x + px, y + py]];
  }

  // Round 12-sided polygon, e.g. a knot filling a joint where straight limb
  // segments meeting at an angle would otherwise leave a wedge of background.
  const ring = (cx, cy, r) => Array.from({ length: 12 }, (_, i) => {
    const a = (i / 12) * Math.PI * 2;
    return [cx + Math.cos(a) * r, cy + Math.sin(a) * r];
  });

  // Scatters items along a ridge (the `decorate` args of `ridges`: yAt, tipX,
  // layout), placed from its tip inland so they stay on the same spots as a
  // resize trims the ridge, and thinned into groups and clearings by slow
  // noise. Each item draws from its own seed, so its shape never depends on
  // how many came before it. `draw(x, crestY, size, rand, index)` returns the
  // item's path.
  //   size, gap   nominal item size and average spacing, in units
  //   clearings   how much of the ridge stays bare (0 = unbroken)
  //   start       first item's distance from the tip, as a share of `size`
  //   step        spacing as [min, extra range] multiples of `gap`
  //   vary        item size as [min, extra range] multiples of `size`
  //   groupScale  length of a group or clearing, in units
  //   margin      how far past either edge items still count, in sizes
  function scatterAlong({ size, gap, clearings = 0, start = 0.5, step = [0.5, 1], vary = [0.6, 0.7], groupScale = 160, margin = 2 },
                        { yAt, tipX, layout: { W } }, seed, draw) {
    const groups = fbm(seed, 2);
    let d = '';
    for (let i = 0, back = size * start; tipX - back > -size * margin; i++) {
      const r = rng(seed * 1000 + i);
      back += gap * (step[0] + r() * step[1]);
      const x = tipX - back;
      if (x > W + size * margin || groups(back / groupScale) < clearings) continue;
      d += draw(x, yAt(x), size * (vary[0] + r() * vary[1]), r, i);
    }
    return d;
  }

  Object.assign(WP.util, { subpath, clockwise, silhouette, along, needle, ring, scatterAlong });
})();
