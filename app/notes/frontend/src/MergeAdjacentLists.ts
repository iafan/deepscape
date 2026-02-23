import { Extension } from '@tiptap/core'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { canJoin } from '@tiptap/pm/transform'
import type { Node as PmNode } from '@tiptap/pm/model'

const listTypes = new Set(['taskList', 'bulletList', 'orderedList'])

/**
 * Find positions where adjacent same-type list nodes can be joined.
 * `contentStart` is the absolute position where the node's children begin
 * (0 for the doc, parentPos+1 for all other nodes).
 */
function findAdjacentListJoins(doc: PmNode): number[] {
  const joins: number[] = []

  function scan(node: PmNode, contentStart: number) {
    let offset = contentStart
    for (let i = 0; i < node.childCount; i++) {
      const child = node.child(i)
      if (i > 0) {
        const prev = node.child(i - 1)
        if (listTypes.has(child.type.name) && child.type.name === prev.type.name) {
          joins.push(offset)
        }
      }
      if (child.childCount > 0) {
        scan(child, offset + 1) // +1 for the child's opening tag
      }
      offset += child.nodeSize
    }
  }

  scan(doc, 0) // doc content starts at position 0
  return joins
}

/**
 * Automatically merges adjacent lists of the same type (taskList, bulletList,
 * orderedList) after every document change. This prevents blank lines in
 * serialized markdown when TipTap splits a list into two separate nodes.
 */
export const MergeAdjacentLists = Extension.create({
  name: 'mergeAdjacentLists',

  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey('mergeAdjacentLists'),
        appendTransaction(transactions, _oldState, newState) {
          if (!transactions.some(tr => tr.docChanged)) return null

          const joinPositions = findAdjacentListJoins(newState.doc)
          if (joinPositions.length === 0) return null

          const { tr } = newState
          // Process from end to start so earlier positions stay valid
          joinPositions.sort((a, b) => b - a)
          for (const pos of joinPositions) {
            const mapped = tr.mapping.map(pos)
            if (canJoin(tr.doc, mapped)) {
              tr.join(mapped)
            }
          }

          return tr.docChanged ? tr : null
        },
      }),
    ]
  },
})
