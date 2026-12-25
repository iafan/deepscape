// A picture: an image, vector or raster, in a box. Pictures are under all strokes.
import { Item } from './item.js';
import { apply, rotate } from './matrix.js';

export class Picture extends Item {
  /**
   * `image` is from image.js, and `box` is the shape: `{ left, top, width, height }`, before the
   * picture is turned and resized.
   */
  constructor(image, box, placing) {
    super(placing);
    this.image = image;
    // A thousandth of the picture's size or finer, whatever units it is in.
    this.decimals = Math.min(8, Math.max(0, Math.ceil(3 - Math.log10(Math.max(box.width, box.height)))));
    const round = v => Number(v.toFixed(this.decimals));
    const { left, top, width, height } = this.box =
      { left: round(box.left), top: round(box.top), width: round(box.width), height: round(box.height) };
    this.center = [left + width / 2, top + height / 2];
    this.halfSize = [width / 2, height / 2];

    const { matrix } = this;
    const corners = [[left, top], [left + width, top], [left, top + height], [left + width, top + height]]
      .map(corner => apply(matrix, ...corner));
    const xs = corners.map(([x]) => x), ys = corners.map(([, y]) => y);
    this.bounds = { left: Math.min(...xs), top: Math.min(...ys), right: Math.max(...xs), bottom: Math.max(...ys) };
  }

  with({ dx = 0, dy = 0, angle = this.angle, scale = this.scale, order = this.order }) {
    const { left, top, width, height } = this.box;
    const box = { left: left + dx, top: top + dy, width, height };
    return new Picture(this.image, box, { id: this.id, order, angle, scale });
  }

  isAt(x, y, reach) {
    const [centerX, centerY] = this.center;
    const [across, down] = rotate(x - centerX, y - centerY, -this.angle);
    return Math.abs(across) <= this.halfSize[0] * this.scale + reach &&
           Math.abs(down) <= this.halfSize[1] * this.scale + reach;
  }

  /** Only by a box all around it, so that strokes on top of a picture can be selected without it. */
  isPickedBy({ left, top, right, bottom }) {
    const { bounds } = this;
    return bounds.left >= left && bounds.right <= right && bounds.top >= top && bounds.bottom <= bottom;
  }
}
