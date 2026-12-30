import type { View } from './main'

// A player for a video or audio file. The server answers range requests for `raw`, so a
// large file streams and seeks without loading whole.
export function mediaView(tag: 'video' | 'audio'): View {
  let player: HTMLMediaElement | undefined
  // Where playback stood when the file was last playable. It outlives a player that never
  // loaded, since a file still being written can't be played on every reload.
  let resume = { time: 0, playing: false, volume: 1, muted: false }

  function render(content: HTMLElement): void {
    const media = document.createElement(tag)
    player = media
    media.controls = true
    media.volume = resume.volume
    media.muted = resume.muted
    media.addEventListener('loadedmetadata', () => {
      if (resume.time > 0) media.currentTime = Math.min(resume.time, media.duration)
      // Rejected when WebKit wants a click before it plays; the controls stay usable.
      if (resume.playing) media.play().catch(() => {})
    }, { once: true })
    media.addEventListener('error', () => {
      if (media === player) showNotice(content, tag)
    })
    // A new URL each time, so a changed file isn't played from what was loaded of the old one.
    media.src = `raw?t=${Date.now()}`
    content.className = 'media-view'
    content.replaceChildren(media)
  }

  function refresh(content: HTMLElement): void {
    const old = player
    if (old) {
      if (old.readyState > 0) {
        resume = { time: old.currentTime, playing: !old.paused, volume: old.volume, muted: old.muted }
      }
      // Closes its connection, which a detached player would hold until it's collected.
      old.removeAttribute('src')
      old.load()
    }
    render(content)
  }

  return { render, refresh }
}

// WebKit reports an unknown codec, a damaged file and a missing one alike.
function showNotice(content: HTMLElement, tag: string): void {
  const box = document.createElement('div')
  const title = document.createElement('strong')
  title.textContent = document.body.dataset.name ?? ''
  box.append(title, `Can\u2019t play this ${tag}: it may be incomplete, or in a format WebKit doesn\u2019t support`)
  content.className = 'notice-view'
  content.replaceChildren(box)
}
