// The strip of controls at the bottom.
import { palette, shownColor } from './palette.js';

export class Toolbar {
  #swatches; #eraser; #select; #paper; #grid;

  constructor({ onColor, onEraser, onSelect, onPaper, onGrid }) {
    this.#eraser = document.getElementById('eraser');
    this.#select = document.getElementById('select');
    this.#paper = document.getElementById('paper');
    this.#grid = document.getElementById('grid');
    this.#swatches = palette.map(({ name }, index) => {
      const button = document.createElement('button');
      button.className = 'swatch';
      button.title = `${name} (${index + 1})`;
      button.setAttribute('aria-label', name);
      button.addEventListener('click', () => onColor(index));
      return button;
    });
    document.getElementById('swatches').append(...this.#swatches);
    this.#eraser.addEventListener('click', onEraser);
    this.#select.addEventListener('click', onSelect);
    this.#paper.addEventListener('click', onPaper);
    this.#grid.addEventListener('click', onGrid);
    // Keeps a clicked button from taking the keyboard focus, and with it the Space key.
    document.getElementById('toolbar').addEventListener('mousedown', e => e.preventDefault());
  }

  show({ mode, color, grid }) {
    this.#swatches.forEach((button, index) => {
      button.style.setProperty('--swatch', shownColor(index));
      button.setAttribute('aria-pressed', String(mode === 'pen' && index === color));
    });
    this.#eraser.setAttribute('aria-pressed', String(mode === 'eraser'));
    this.#select.setAttribute('aria-pressed', String(mode === 'select'));
    this.#grid.dataset.grid = grid;
  }
}
