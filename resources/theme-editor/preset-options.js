// Builds a preset picker's options for Settings and the theme editor, so both list presets the
// same way: Default, other built-in presets, the user's own, then Ghostty's, with a line between
// the groups.
//
// `entries` is a kind's list from the bridge's `getThemePresets`, already in order. A `selected`
// preset that isn't in it (its file is gone or broken) gets an entry of its own, so the picker
// shows what's selected instead of going blank.
function presetOptions(entries, selected) {
  const options = [];
  let section = null;
  for (const entry of entries) {
    if (section && entry.section !== section) options.push({ separator: true });
    section = entry.section;
    options.push({ value: entry.id, label: entry.name });
  }
  if (selected && !entries.some((entry) => entry.id === selected)) {
    const name = selected.replace(/^(builtin|ghostty):/, '');
    options.push({ separator: true }, { value: selected, label: `${name} (not available)` });
  }
  return options;
}
