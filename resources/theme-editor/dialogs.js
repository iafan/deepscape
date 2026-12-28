// The editor's two questions: what to do with unsaved changes, and what to call a new preset.

const $ = (id) => document.getElementById(id);

// Resolves with 'save', 'discard' or 'cancel' (also for Escape).
export function askUnsaved(name) {
  const dialog = $('unsaved');
  dialog.querySelector('p').textContent = `“${name}” has unsaved changes.`;
  dialog.returnValue = 'cancel';
  dialog.showModal();
  return new Promise((resolve) => {
    dialog.addEventListener('close', () => resolve(dialog.returnValue || 'cancel'), { once: true });
  });
}

// Asks for a name and saves with `save(name, replacing)`, staying open while the name is taken or
// can't be used. Resolves with the save's result, or null when cancelled.
export function askName(suggestion, save) {
  const dialog = $('save-as-dialog');
  const input = $('save-as-name');
  const confirm = $('save-as-confirm');
  const message = $('save-as-message');
  const form = dialog.querySelector('form');
  let replacing = false;
  let result = null;

  const reset = () => {
    replacing = false;
    confirm.textContent = 'Save';
    message.textContent = '';
  };
  const submit = async (e) => {
    e.preventDefault();
    confirm.disabled = true;
    try {
      const saved = await save(input.value, replacing);
      if (saved.nameTaken) {
        replacing = true;
        confirm.textContent = 'Replace';
        message.textContent = 'You already have a preset with this name. Replace it?';
      } else {
        result = saved;
        dialog.close();
      }
    } catch (error) {
      message.textContent = String(error.message ?? error);
    }
    confirm.disabled = false;
  };
  const cancel = () => dialog.close();

  reset();
  input.value = suggestion;
  // A changed name hasn't been agreed to replace anything.
  input.addEventListener('input', reset);
  form.addEventListener('submit', submit);
  $('save-as-cancel').addEventListener('click', cancel);
  dialog.showModal();
  input.select();
  return new Promise((resolve) => {
    dialog.addEventListener('close', () => {
      input.removeEventListener('input', reset);
      form.removeEventListener('submit', submit);
      $('save-as-cancel').removeEventListener('click', cancel);
      resolve(result);
    }, { once: true });
  });
}
