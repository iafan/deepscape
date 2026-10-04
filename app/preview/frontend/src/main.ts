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

const content = document.getElementById('content')!

// Renders the file's source into the page, keeping the scroll position so a live reload
// doesn't jump back to the top.
async function render(): Promise<void> {
  const response = await fetch('raw', { cache: 'no-store' })
  const markdown = await response.text()
  const scrollX = window.scrollX
  const scrollY = window.scrollY

  usedSlugs = new Map()
  content.innerHTML = marked.parse(markdown) as string
  renderFrontmatterBlocks()
  await renderMermaidDiagrams()
  renderTreeBlocks()

  window.scrollTo(scrollX, scrollY)
}

window.addEventListener('message', (e) => {
  // The tab's args changed: reload on them (see pluginkit.ArgsChanged).
  if (e.data?.type === 'args') {
    location.replace('?' + e.data.query)
    return
  }
  // The file changed on disk (see notifyBatch in main.go).
  if (e.data?.type === 'fetch') render()
})

render()
