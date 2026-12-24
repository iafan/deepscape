import { Editor } from '@tiptap/react'
import StarterKit from '@tiptap/starter-kit'
import { Markdown } from '@tiptap/markdown'
import Typography from '@tiptap/extension-typography'
import { TaskList, TaskItem } from '@tiptap/extension-list'
import { DocumentSync } from '../../../pluginkit/document/web/document-sync.js'
import { FileDialogs } from '../../../pluginkit/document/web/file-dialogs.js'
import { ManipulateListItems } from './ManipulateListItems'
import { MergeAdjacentLists } from './MergeAdjacentLists'
import { NoteEditor } from './NoteEditor'
import { OrderedListStart } from './OrderedListStart'

/**
 * The tab's editor. It lives as long as the page, outside React: TipTap's `useEditor` can
 * replace the editor while the page starts, which would leave the note loading into a
 * destroyed one.
 */
export const editor = new Editor({
  extensions: [StarterKit.configure({ orderedList: false }), OrderedListStart, TaskList, TaskItem.configure({ nested: true }), ManipulateListItems, MergeAdjacentLists, Typography, Markdown],
  content: '',
  editorProps: {
    scrollMargin: { top: 80, bottom: 80, left: 0, right: 0 },
    scrollThreshold: { top: 80, bottom: 80, left: 0, right: 0 },
  },
})

const note = new NoteEditor(editor, () => sync.schedule())
const sync = new DocumentSync({
  editor: note,
  // The dot shows while the note can't be saved.
  onStatus: () => { document.title = sync.blocked ? '• Notes' : 'Notes' },
  sendDelay: 300,
})
const fileDialogs = new FileDialogs({
  sync,
  editor: note,
  types: [{ description: 'Markdown', accept: { 'text/markdown': ['.md'] } }],
  draftName: 'Note.md',
})

window.addEventListener('keydown', e => {
  if (!e.metaKey || e.ctrlKey || e.altKey) return
  const key = e.key.toLowerCase()
  if (key === 's') {
    if (!e.repeat) fileDialogs.save(e.shiftKey)
  } else if (key === 'o' && !e.shiftKey) {
    if (!e.repeat) fileDialogs.open()
  } else {
    return
  }
  e.preventDefault()
})

/** Loads the tab's note into the editor. */
export async function loadNote() {
  try {
    await sync.load()
    editor.commands.focus('start')
  } catch (error) {
    alert(`This tab’s note couldn’t be loaded, so what you write here is kept only if you save it. ${(error as Error).message}`)
  }
}
