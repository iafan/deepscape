// The images of the drawing's pictures. The app keeps their data (images.go): the page sends an
// image once, when it comes in, and gets an id, which stands for it in the drawing's text.

/** The kinds of image a drawing can hold, the ones the app takes (`imageTypes` in images.go). */
export const imageTypes = ['image/svg+xml', 'image/png', 'image/jpeg', 'image/gif', 'image/webp'];

// By id; each a promise, so that an image is fetched once however many pictures show it.
const images = new Map();

/** Registers a blob's image with the app. Returns `{ id, data, element, isVector }`. */
export async function addImage(blob) {
  const response = await fetch('image', { method: 'POST', headers: { 'Content-Type': blob.type }, body: blob });
  if (!response.ok) throw new Error(await response.text());
  return imageById(await response.text());
}

/** Registers the image in a data URL, unless it is one the page has. */
export async function addImageData(data) {
  for (const known of await Promise.allSettled(images.values())) {
    if (known.value?.data === data) return known.value;
  }
  return addImage(await (await fetch(data)).blob());
}

export function imageById(id) {
  if (!images.has(id)) {
    const loading = load(id);
    images.set(id, loading);
    loading.catch(() => images.delete(id));
  }
  return images.get(id);
}

async function load(id) {
  const response = await fetch(`image/${id}`);
  if (!response.ok) throw new Error('One of its pictures is missing.');
  const blob = await response.blob();
  // Kept as a data URL, since the clipboard takes a copied picture only right away.
  const data = await dataURL(blob);
  // An SVG in an image element runs no scripts and loads nothing from outside.
  const element = new Image();
  element.src = data;
  await element.decode().catch(() => { throw new Error('One of its pictures can’t be shown.'); });
  return { id, data, element, isVector: blob.type.startsWith('image/svg+xml') };
}

function dataURL(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = () => reject(reader.error);
    reader.readAsDataURL(blob);
  });
}
