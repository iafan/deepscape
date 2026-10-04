import hljs from 'highlight.js/lib/common'

// How much of a file the view loads: a log or a data dump can be far bigger than anyone
// reads in a preview, and the page holds all of it.
const MAX_BYTES = 4_000_000
// Above this, the source shows unhighlighted, since highlighting a large file stalls the page.
const MAX_HIGHLIGHT = 500_000

// Renders the file's source with line numbers, highlighted in the language its name gives.
export async function renderCode(content: HTMLElement): Promise<void> {
  const response = await fetch(`raw?max=${MAX_BYTES}`, { cache: 'no-store' })
  const source = await response.text()
  // Sent only when the file was cut short (handleRaw in routes.go).
  const fullSize = Number(response.headers.get('X-Preview-Size'))

  const code = document.createElement('code')
  const language = languageOf(document.body.dataset.name ?? '')
  if (language !== 'plaintext' && source.length <= MAX_HIGHLIGHT) {
    code.className = `hljs language-${language}`
    code.innerHTML = hljs.highlight(source, { language, ignoreIllegals: true }).value
  } else {
    code.textContent = source
  }

  // One number per line; a final newline ends the last line rather than starting another.
  const lineCount = source.split('\n').length - (source.endsWith('\n') ? 1 : 0)
  const gutter = document.createElement('pre')
  gutter.className = 'gutter'
  gutter.setAttribute('aria-hidden', 'true')
  gutter.textContent = Array.from({ length: Math.max(1, lineCount) }, (_, i) => i + 1).join('\n')

  const pre = document.createElement('pre')
  pre.className = 'source'
  pre.append(code)

  const view = document.createElement('div')
  view.className = 'code-view'
  view.append(gutter, pre)
  content.replaceChildren(view)

  if (fullSize) {
    const note = document.createElement('p')
    note.className = 'truncated'
    note.textContent = `Showing the first ${formatSize(MAX_BYTES)} of ${formatSize(fullSize)}.`
    content.append(note)
  }
}

// highlight.js knows each language by its usual extensions (go, ts, yml, h, …). A few files
// are known by their whole name instead.
function languageOf(name: string): string {
  const lower = name.toLowerCase()
  if (lower === 'makefile' || lower === 'gnumakefile') return 'makefile'
  if (/^\.(bash|zsh)(rc|_profile)$|^\.(profile|zshenv)$/.test(lower)) return 'bash'
  const dot = lower.lastIndexOf('.')
  const ext = dot > 0 ? lower.slice(dot + 1) : ''
  return ext && hljs.getLanguage(ext) ? ext : 'plaintext'
}

function formatSize(bytes: number): string {
  return bytes >= 1_000_000 ? `${(bytes / 1_000_000).toFixed(1)} MB` : `${Math.round(bytes / 1000)} KB`
}
