// Solid scenery in 3D, painted as flat planes of color: a level camera,
// frames that turn a building into place, which faces turn toward the eye,
// the color a surface takes in the light and with distance, and a painter
// that merges runs of one color into single paths. Shared by the scenes
// that build towns and houses (Old Town, Northern Lights). Added to
// `Wallpaper.util`.
(() => {
  const WP = window.Wallpaper;
  const { mix, smooth, clamp01, silhouette } = WP.util;

  const dot3 = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  // A level camera `eye` meters up with focal length `focal` (scene units),
  // so walls stay upright like a painter's, standing on the ground at `from`
  // [x, z] (default the origin) and looking along z. World x runs right, y
  // up, z away from the viewer, in meters; the ground is y = 0 and its far
  // edge meets the layout's `horizon`.
  //   at(point)      where a world point lands on screen
  //   depth(z)       how far ahead of the camera world z lies
  //   scale(z)       scene units per meter at world z
  //   reach(z)       half-width of the ground in view at world z, either side
  //                  of the camera's x, with a margin
  //   faces(n, pt)   whether a face with normal n through world point pt
  //                  turns toward the eye; faces turned away are dropped
  const camera = ({ W, horizon }, { focal, eye, from = [0, 0] }) => {
    const [cx, cz] = from;
    return {
      from,
      at: ([x, y, z]) => [W / 2 + (focal * (x - cx)) / (z - cz), horizon + (focal * (eye - y)) / (z - cz)],
      depth: z => z - cz,
      scale: z => focal / (z - cz),
      reach: z => ((W / 2 + 60) * (z - cz)) / focal,
      faces: (n, [x, y, z]) => dot3(n, [cx - x, eye - y, cz - z]) > 0,
    };
  };

  // Turns local coordinates (x along a building's front, z back from it) by
  // `angle` about the vertical through (cx, cz).
  const frame = (cx, cz, angle) => {
    const c = Math.cos(angle), s = Math.sin(angle);
    return { point: ([x, y, z]) => [cx + x * c - z * s, y, cz + x * s + z * c], normal: ([x, y, z]) => [x * c - z * s, y, x * s + z * c] };
  };

  // Distance bands, for haze: `count` steps from `near` to `far` meters on a
  // log scale, so the near ground gets as many steps as the far distance.
  //   of(z)      the band a distance from the camera falls in
  //   z(b)       a band's middle distance
  //   list(cam)  every band as { id, d: distance share 0–1, y: its ground
  //              line on screen }, for `hazeToSky`
  const distanceBands = (near, far, count) => {
    const of = z => Math.max(0, Math.min(count - 1, Math.floor((Math.log(z / near) / Math.log(far / near)) * count)));
    const z = b => near * (far / near) ** ((b + 0.5) / count);
    return { of, z, list: cam => Array.from({ length: count }, (_, b) => ({ id: `b${b}`, d: (b + 0.5) / count, y: cam.at([cam.from[0], 0, cam.from[1] + z(b)])[1] })) };
  };

  // A surface's color in this light: its paint, lit or shaded by `k` (how
  // squarely it meets the light, 0–1) — lit faces take the palette's
  // `light` tint by `lightA`, shaded ones cool toward the sky — then sunk
  // toward night blue by the palette's `dim`.
  const NIGHT = '#0b0e1c';
  const shade = (p, paint, k) => {
    const lit = mix(paint, p.light, p.lightA), dark = mix(mix(paint, p.sky[1], 0.3), '#000000', 0.3);
    return mix(mix(dark, lit, k), NIGHT, p.dim);
  };
  // Blends a color with distance `d` (0 near, 1 far) toward the sky at its
  // height `y`, by up to `fade` for the farthest; the blend mostly lifts at
  // night, so far land stays dark against the sky.
  const hazeToSky = (p, color, d, y, fade) => mix(color, WP.util.skyAt(p, y, WP.util.H), fade * d * d * (1 - 0.8 * p.stars));

  // Draws polygons in order into `parent`, merging runs of one class into
  // one path (classes are prefixed with `pre`); records every class drawn
  // in `used`, if given.
  function painter(parent, pre, used) {
    let cls = null, list = [];
    const flush = () => {
      if (list.length) {
        WP.util.el('path', { d: silhouette(list), class: pre + cls }, parent);
        if (used) used.add(cls);
      }
      list = [];
    };
    return {
      draw(c, pts) {
        if (c !== cls) { flush(); cls = c; }
        list.push(pts);
      },
      flush,
    };
  }
  // Orders faces ([stage, class, points]) by stage, then class, so a
  // painter merges as many as it can without changing what covers what.
  const byStage = (a, b) => a[0] - b[0] || (a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0);

  // How lit a light on a schedule is at hour h (0–1): `spans` are [on, off]
  // hours, each switching over SWITCH_H hours. Hours past midnight count on
  // from 24, so an evening never wraps.
  const SWITCH_H = 0.05;
  const litAt = (h, spans) => Math.max(0, ...spans.map(([on, off]) => {
    const t = on >= 12 && h < 12 ? h + 24 : h;
    return smooth(clamp01((t - on) / SWITCH_H)) * smooth(clamp01((off - t) / SWITCH_H));
  }));

  Object.assign(WP.util, { dot3, camera, frame, distanceBands, shade, hazeToSky, painter, byStage, litAt });
})();
