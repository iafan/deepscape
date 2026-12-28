// The menu a click in the preview opens: the settings behind the clicked item, with their values.

const menu = document.getElementById('menu');

// items: { label, key, value, swatch } or { separator: true }. `onChoose` gets the chosen key.
export function showMenu(items, x, y, onChoose) {
  menu.replaceChildren(...items.map((item) => {
    if (item.separator) return document.createElement('hr');
    const swatch = item.swatch ? dsEl('span', { class: 'swatch' }) : null;
    if (swatch) swatch.style.background = item.value;
    const button = dsEl('button', { type: 'button', role: 'menuitem', title: item.value },
      dsEl('span', { class: 'label' }, item.label), swatch, dsEl('span', { class: 'value' }, item.value));
    button.addEventListener('click', () => {
      hideMenu();
      onChoose(item.key);
    });
    return button;
  }));
  menu.hidden = false;
  // Kept inside the window, whichever edge the click was near.
  const { width, height } = menu.getBoundingClientRect();
  menu.style.left = `${Math.max(8, Math.min(x, innerWidth - width - 8))}px`;
  menu.style.top = `${Math.max(8, Math.min(y, innerHeight - height - 8))}px`;
  menu.querySelector('button')?.focus();
}

export function hideMenu() { menu.hidden = true; }

menu.addEventListener('keydown', (e) => {
  const buttons = [...menu.querySelectorAll('button')];
  const index = buttons.indexOf(document.activeElement);
  if (e.key === 'ArrowDown') buttons[(index + 1) % buttons.length].focus();
  else if (e.key === 'ArrowUp') buttons[(index - 1 + buttons.length) % buttons.length].focus();
  else if (e.key === 'Escape') hideMenu();
  else return;
  e.preventDefault();
});
document.addEventListener('pointerdown', (e) => { if (!menu.contains(e.target)) hideMenu(); });
window.addEventListener('resize', hideMenu);
