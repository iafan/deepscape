import type { Editor } from '@tiptap/react'
import { closeHistory } from '@tiptap/pm/history'
import type { Node as PmNode } from '@tiptap/pm/model'
import type { DocumentEditor } from '../../../pluginkit/document/web/document-sync.js'

/** The note in a TipTap editor as the document that `DocumentSync` keeps in the tab's file. */
export class NoteEditor implements DocumentEditor<PmNode> {
  revision = 0
  private savedRevision = 0
  private readonly editor: Editor

  /** `onEdit` runs after each change to the note. */
  constructor(editor: Editor, onEdit: () => void) {
    this.editor = editor
    editor.on('update', () => {
      this.revision++
      onEdit()
    })
  }

  get edited() {
    return this.revision !== this.savedRevision
  }

  get isEmpty() {
    return this.editor.isEmpty
  }

  markSaved(revision: number) {
    this.savedRevision = revision
  }

  text() {
    // TipTap keeps an empty paragraph after a closing list or code block, for the cursor to go
    // to. In Markdown it would be a line with `&nbsp;`, so blank paragraphs at the end are left out.
    const { doc } = this.editor.state
    let end = doc.childCount
    while (end > 0 && isBlankParagraph(doc.child(end - 1))) end--
    const content = doc.content.toJSON()?.slice(0, end) ?? []
    return this.editor.markdown!.serialize({ type: 'doc', content })
  }

  parse(text: string): PmNode {
    const { schema, markdown } = this.editor
    const parsed = schema.nodeFromJSON(markdown!.parse(text))
    // A document holds at least one block, which empty text has none of.
    return parsed.childCount ? parsed : schema.topNodeType.createAndFill()!
  }

  load(note: PmNode) {
    const { state, view } = this.editor
    view.dispatch(state.tr
      .replaceWith(0, state.doc.content.size, note.content)
      // Undo stops at the note as loaded, not at an empty page.
      .setMeta('addToHistory', false)
      .setMeta('preventUpdate', true))
  }

  replace(note: PmNode) {
    const { state, view } = this.editor
    // Only what differs is replaced, so the cursor and the scroll position stay with the text
    // around them. It is an undo step of its own, apart from typing just before it.
    const from = state.doc.content.findDiffStart(note.content)
    const end = state.doc.content.findDiffEnd(note.content)
    if (from === null || !end) return
    // The same text at both ends of a change can be counted twice.
    const overlap = Math.max(0, from - Math.min(end.a, end.b))
    let tr = state.tr.replace(from, end.a + overlap, note.slice(from, end.b + overlap))
    if (!tr.doc.eq(note)) tr = state.tr.replaceWith(0, state.doc.content.size, note.content)
    view.dispatch(closeHistory(tr))
  }
}

function isBlankParagraph(node: PmNode) {
  return node.type.name === 'paragraph' && node.childCount === 0
}
