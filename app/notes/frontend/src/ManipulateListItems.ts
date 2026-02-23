import { Extension } from '@tiptap/core'
import { TextSelection } from '@tiptap/pm/state'
import type { EditorState } from '@tiptap/pm/state'
import type { Node as PmNode } from '@tiptap/pm/model'

const listTypes = new Set(['taskList', 'bulletList', 'orderedList'])
const itemTypes = new Set(['taskItem', 'listItem'])

function findListItem(state: EditorState) {
  const { $from } = state.selection
  for (let depth = $from.depth; depth > 0; depth--) {
    const node = $from.node(depth)
    if (itemTypes.has(node.type.name)) {
      return { node, pos: $from.before(depth), depth }
    }
  }
  return null
}

// Find the first sub-list child within an item node.
function findSubList(item: PmNode): { offset: number; node: PmNode } | null {
  let offset = 0
  for (let i = 0; i < item.childCount; i++) {
    const child = item.child(i)
    if (listTypes.has(child.type.name)) {
      return { offset, node: child }
    }
    offset += child.nodeSize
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
        const { tr } = editor.state
        tr.setNodeMarkup(pos, undefined, { ...node.attrs, checked: !node.attrs.checked })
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
        const currentItem = parent.child(index)
        const cursorOffset = editor.state.selection.$from.pos - pos

        if (index > 0) {
          const prevItem = parent.child(index - 1)
          const subList = findSubList(prevItem)

          if (subList) {
            // Previous sibling has a sub-list — nest as its last child
            const prevItemPos = pos - prevItem.nodeSize
            const subListEndContent = prevItemPos + 1 + subList.offset + subList.node.nodeSize - 1

            const { tr } = editor.state
            tr.delete(pos, pos + currentItem.nodeSize)
            const insertPos = tr.mapping.map(subListEndContent)
            tr.insert(insertPos, currentItem)
            tr.setSelection(TextSelection.create(tr.doc, insertPos + cursorOffset))
            tr.scrollIntoView()
            editor.view.dispatch(tr)
          } else {
            // Simple swap
            const start = pos - prevItem.nodeSize
            const end = pos + currentItem.nodeSize
            const { tr } = editor.state
            tr.replaceWith(start, end, [currentItem, prevItem])
            tr.setSelection(TextSelection.create(tr.doc, start + cursorOffset))
            tr.scrollIntoView()
            editor.view.dispatch(tr)
          }
          return true
        }

        // First child — lift out before parent item
        if ($pos.depth >= 2 && itemTypes.has($pos.node($pos.depth - 1).type.name)) {
          const grandparentPos = $pos.before($pos.depth - 1)
          const parentListPos = $pos.before($pos.depth)
          const { tr } = editor.state

          if (parent.childCount === 1) {
            // Only child — delete the entire sub-list
            tr.delete(parentListPos, parentListPos + parent.nodeSize)
          } else {
            tr.delete(pos, pos + currentItem.nodeSize)
          }

          const insertPos = tr.mapping.map(grandparentPos)
          tr.insert(insertPos, currentItem)
          tr.setSelection(TextSelection.create(tr.doc, insertPos + cursorOffset))
          tr.scrollIntoView()
          editor.view.dispatch(tr)
          return true
        }

        return true
      },

      'Mod-ArrowDown': ({ editor }) => {
        const found = findListItem(editor.state)
        if (!found) return false

        const { pos } = found
        const $pos = editor.state.doc.resolve(pos)
        const parent = $pos.parent
        const index = $pos.index($pos.depth)
        const currentItem = parent.child(index)
        const cursorOffset = editor.state.selection.$from.pos - pos

        if (index < parent.childCount - 1) {
          const nextItem = parent.child(index + 1)
          const subList = findSubList(nextItem)

          if (subList) {
            // Next sibling has a sub-list — nest as its first child
            const nextItemPos = pos + currentItem.nodeSize
            const subListContentPos = nextItemPos + 1 + subList.offset + 1

            const { tr } = editor.state
            tr.delete(pos, pos + currentItem.nodeSize)
            const insertPos = tr.mapping.map(subListContentPos)
            tr.insert(insertPos, currentItem)
            tr.setSelection(TextSelection.create(tr.doc, insertPos + cursorOffset))
            tr.scrollIntoView()
            editor.view.dispatch(tr)
          } else {
            // Simple swap
            const start = pos
            const end = pos + currentItem.nodeSize + nextItem.nodeSize
            const { tr } = editor.state
            tr.replaceWith(start, end, [nextItem, currentItem])
            tr.setSelection(TextSelection.create(tr.doc, start + nextItem.nodeSize + cursorOffset))
            tr.scrollIntoView()
            editor.view.dispatch(tr)
          }
          return true
        }

        // Last child — lift out after parent item
        if ($pos.depth >= 2 && itemTypes.has($pos.node($pos.depth - 1).type.name)) {
          const grandparent = $pos.node($pos.depth - 1)
          const grandparentPos = $pos.before($pos.depth - 1)
          const grandparentEnd = grandparentPos + grandparent.nodeSize
          const parentListPos = $pos.before($pos.depth)
          const { tr } = editor.state

          if (parent.childCount === 1) {
            tr.delete(parentListPos, parentListPos + parent.nodeSize)
          } else {
            tr.delete(pos, pos + currentItem.nodeSize)
          }

          const insertPos = tr.mapping.map(grandparentEnd)
          tr.insert(insertPos, currentItem)
          tr.setSelection(TextSelection.create(tr.doc, insertPos + cursorOffset))
          tr.scrollIntoView()
          editor.view.dispatch(tr)
          return true
        }

        return true
      },
    }
  },
})
