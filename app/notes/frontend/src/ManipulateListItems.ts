import { Extension } from '@tiptap/core'
import { TextSelection } from '@tiptap/pm/state'
import type { EditorState } from '@tiptap/pm/state'

function findListItem(state: EditorState) {
  const { $from } = state.selection
  for (let depth = $from.depth; depth > 0; depth--) {
    const node = $from.node(depth)
    if (node.type.name === 'taskItem' || node.type.name === 'listItem') {
      return { node, pos: $from.before(depth), depth }
    }
  }
  return null
}

export const ManipulateListItems = Extension.create({
  name: 'manipulateListItems',

  addKeyboardShortcuts() {
    return {
      'Mod-Enter': ({ editor }) => {
        const found = findListItem(editor.state)
        if (!found || found.node.type.name !== 'taskItem') return false

        const { pos, node } = found
        const checked = node.attrs.checked
        const { tr } = editor.state
        tr.setNodeMarkup(pos, undefined, { ...node.attrs, checked: !checked })
        editor.view.dispatch(tr)
        return true
      },

      'Mod-ArrowUp': ({ editor }) => {
        const found = findListItem(editor.state)
        if (!found) return false

        const { pos } = found
        const $pos = editor.state.doc.resolve(pos)
        const parent = $pos.parent
        const index = $pos.index($pos.depth)

        if (index === 0) return true

        const currentItem = parent.child(index)
        const prevItem = parent.child(index - 1)
        const cursorOffset = editor.state.selection.$from.pos - pos

        // Swap: replace both items with [current, prev]
        const start = pos - prevItem.nodeSize
        const end = pos + currentItem.nodeSize
        const { tr } = editor.state
        tr.replaceWith(start, end, [currentItem, prevItem])

        // Cursor: item moved to `start`, offset stays the same
        const newCursor = start + cursorOffset
        tr.setSelection(TextSelection.create(tr.doc, newCursor))
        tr.scrollIntoView()

        editor.view.dispatch(tr)
        return true
      },

      'Mod-ArrowDown': ({ editor }) => {
        const found = findListItem(editor.state)
        if (!found) return false

        const { pos } = found
        const $pos = editor.state.doc.resolve(pos)
        const parent = $pos.parent
        const index = $pos.index($pos.depth)

        if (index >= parent.childCount - 1) return true

        const currentItem = parent.child(index)
        const nextItem = parent.child(index + 1)
        const cursorOffset = editor.state.selection.$from.pos - pos

        // Swap: replace both items with [next, current]
        const start = pos
        const end = pos + currentItem.nodeSize + nextItem.nodeSize
        const { tr } = editor.state
        tr.replaceWith(start, end, [nextItem, currentItem])

        // Cursor: item moved to `start + nextItem.nodeSize`, offset stays the same
        const newCursor = start + nextItem.nodeSize + cursorOffset
        tr.setSelection(TextSelection.create(tr.doc, newCursor))
        tr.scrollIntoView()

        editor.view.dispatch(tr)
        return true
      },
    }
  },
})
