import { renderMarkdown } from './markdown'
import { renderCode } from './code'
import { mediaView } from './media'
import './highlight.css'
import './views.css'

// The page's view, chosen by the server from the file (pageFor in pages.go): `render` fills
// #content at load, `refresh` brings it up to date when the file changes on disk. A view
// the server renders whole has nothing to fill, and reloads to refresh.
export interface View {
  render(content: HTMLElement): Promise<void> | void
  refresh(content: HTMLElement): Promise<void> | void
}

const views: Record<string, View> = {
  markdown: { render: renderMarkdown, refresh: renderMarkdown },
  code: { render: renderCode, refresh: renderCode },
  image: {
    render() {},
    refresh(content) {
      // A new URL, so the image loads again rather than from the cache.
      content.querySelector('img')!.src = `raw?t=${Date.now()}`
    },
  },
  video: mediaView('video'),
  audio: mediaView('audio'),
  notice: { render() {}, refresh: () => location.reload() },
}

const view = views[document.body.dataset.view ?? ''] ?? views.notice
const content = document.getElementById('content')!

// Keeps the scroll position, so a live reload doesn't jump back to the top.
async function refresh(): Promise<void> {
  const { scrollX, scrollY } = window
  await view.refresh(content)
  window.scrollTo(scrollX, scrollY)
}

window.addEventListener('message', (e) => {
  // The tab's args changed: reload on them (see pluginkit.ArgsChanged).
  if (e.data?.type === 'args') {
    location.replace('?' + e.data.query)
    return
  }
  // The file changed on disk (see notifyBatch in main.go).
  if (e.data?.type === 'fetch') refresh()
})

view.render(content)
