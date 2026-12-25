// A context menu. It closes with a choice, a press outside it, a key, or when the page scrolls,
// is resized or loses the focus.

export class Menu {
  #element = document.createElement('div');

  constructor() {
    this.#element.className = 'menu';
    this.#element.setAttribute('role', 'menu');
    this.#element.hidden = true;
    document.body.append(this.#element);
    // Keeps the keyboard focus, and with it the shortcuts, on the page.
    this.#element.addEventListener('mousedown', e => e.preventDefault());

    // Capturing, so that the press or key that closes the menu does nothing else.
    addEventListener('pointerdown', e => {
      if (this.isOpen && !this.#element.contains(e.target)) this.#dismiss(e);
    }, true);
    addEventListener('keydown', e => {
      if (!this.isOpen) return;
      if (e.key === 'Escape') this.#dismiss(e);
      else this.close();
    }, true);
    for (const type of ['wheel', 'resize', 'blur']) addEventListener(type, () => this.close(), true);
  }

  get isOpen() {
    return !this.#element.hidden;
  }

  #dismiss(e) {
    e.preventDefault();
    e.stopPropagation();
    this.close();
  }

  close() {
    this.#element.hidden = true;
  }

  /**
   * Opens at a page point. `groups` are lists of `{ label, keys, action }`, with a line between
   * them; an entry without an `action` is dimmed.
   */
  open(x, y, groups) {
    this.#element.replaceChildren(...groups.filter(group => group.length).flatMap((group, i) => {
      const entries = group.map(entry => this.#entry(entry));
      return i ? [document.createElement('hr'), ...entries] : entries;
    }));
    this.#element.hidden = false;
    const { offsetWidth, offsetHeight } = this.#element;
    const margin = 4;
    this.#element.style.left = `${Math.max(margin, Math.min(x, innerWidth - offsetWidth - margin))}px`;
    this.#element.style.top = `${Math.max(margin, Math.min(y, innerHeight - offsetHeight - margin))}px`;
  }

  #entry({ label, keys = '', action }) {
    const button = document.createElement('button');
    button.setAttribute('role', 'menuitem');
    button.disabled = !action;
    const shortcut = document.createElement('kbd');
    shortcut.textContent = keys;
    button.append(label, shortcut);
    button.addEventListener('click', () => {
      this.close();
      action();
    });
    return button;
  }
}
