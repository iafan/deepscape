import { marked } from 'marked'
import { markedHighlight } from 'marked-highlight'
import hljs from 'highlight.js/lib/common'
import { mermaidExtension, renderMermaidDiagrams } from 'marked-mermaid-flowchart'
import { treeExtension, renderTreeBlocks } from 'marked-tree-to-html'
import { frontmatterExtension, renderFrontmatterBlocks } from 'marked-frontmatter'
import './markdown.css'

// Heading text as a URL fragment, so in-page links like `#environment-variables` resolve.
function slugify(text: string): string {
  return text
    .toLowerCase()
    .trim()
    .replace(/<[^>]*>/g, '')
    .replace(/[^\w\s-]/g, '')
    .replace(/\s+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '')
}

// Slugs taken so far in the current render; a repeated heading gets `-1`, `-2`… as on GitHub,
// so every heading stays linkable. Reset by `render`.
let usedSlugs = new Map<string, number>()

function uniqueSlug(text: string): string {
  const slug = slugify(text)
  const count = usedSlugs.get(slug) ?? 0
  usedSlugs.set(slug, count + 1)
  return count === 0 ? slug : `${slug}-${count}`
}

// The frontmatter extension must come first, so a leading `---` block isn't read as a rule;
// the block extensions come before highlighting, which would otherwise claim their code fences.
marked.use({ extensions: [frontmatterExtension, mermaidExtension, treeExtension] })

marked.use({
  renderer: {
    heading({ tokens, depth }) {
      const text = this.parser.parseInline(tokens)
      return `<h${depth} id="${uniqueSlug(text)}">${text}</h${depth}>\n`
    },
  },
})

marked.use(markedHighlight({
  langPrefix: 'hljs language-',
  highlight(code, lang) {
    const language = hljs.getLanguage(lang) ? lang : 'plaintext'
    return hljs.highlight(code, { language }).value
  },
}))

// Single newlines stay soft, as on GitHub: docs hard-wrap their paragraphs.
marked.setOptions({ gfm: true, breaks: false })

// A URL that names its own scheme (`https:`, `data:`, `deepscape:`…) or host (`//…`), which the
// page loads as is.
const externalURL = /^([a-z][a-z\d+.-]*:|\/\/)/i

// Points each local image at the server's @root/ route (rootRoute in routes.go), resolving its
// path as GitHub does: from the tab's root when it starts with `/`, otherwise from `dir`, the
// file's folder under that root. `..` stops at the root.
function resolveImages(fragment: DocumentFragment, dir: string): void {
  const encoded = dir.split('/').map(encodeURIComponent).join('/')
  const folder = new URL(dir ? `${encoded}/` : '', 'file:///')
  for (const img of fragment.querySelectorAll('img[src]')) {
    const src = img.getAttribute('src')!
    if (!src || src.startsWith('#') || externalURL.test(src)) continue
    const url = new URL(src, folder)
    img.setAttribute('src', `@root${url.pathname}${url.search}${url.hash}`)
  }
}

// Carries an image's `height` attribute over to `max-height`: the stylesheet's `height: auto`,
// which keeps the proportions of an image narrowed to fit the pane, overrides the attribute.
function applyImageHeights(fragment: DocumentFragment): void {
  for (const img of fragment.querySelectorAll<HTMLImageElement>('img[height]')) {
    const height = /^\s*(\d+(?:\.\d+)?)\s*(?:px)?\s*$/i.exec(img.getAttribute('height')!)
    if (height) img.style.maxHeight = `${height[1]}px`
  }
}

// Renders the file's source into `content`.
export async function renderMarkdown(content: HTMLElement): Promise<void> {
  const response = await fetch('raw', { cache: 'no-store' })
  const markdown = await response.text()

  usedSlugs = new Map()
  // Parsed into a template, which loads nothing, so no image is requested before its path is
  // resolved.
  const template = document.createElement('template')
  template.innerHTML = marked.parse(markdown) as string
  resolveImages(template.content, content.dataset.dir ?? '')
  applyImageHeights(template.content)
  content.replaceChildren(template.content)
  renderFrontmatterBlocks()
  await renderMermaidDiagrams()
  renderTreeBlocks()
}
