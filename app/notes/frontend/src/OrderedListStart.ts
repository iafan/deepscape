import { mergeAttributes } from '@tiptap/core'
import { OrderedList } from '@tiptap/extension-list'

/*
 * Ordered lists are numbered by a CSS counter rather than the native ::marker
 * (see `.tiptap ol` in App.css — the native marker drifts under page zoom).
 * A pure-CSS counter can't read the <ol start> attribute, so mirror a non-1
 * start into the `--ds-ol-start` custom property that `counter-reset` seeds
 * from, keeping lists that begin partway through numbered correctly.
 */
export const OrderedListStart = OrderedList.extend({
  renderHTML({ HTMLAttributes }) {
    const { start, ...rest } = HTMLAttributes
    if (start == null || start === 1) {
      return ['ol', mergeAttributes(this.options.HTMLAttributes, rest), 0]
    }
    const merged = mergeAttributes(this.options.HTMLAttributes, HTMLAttributes)
    const existing = typeof merged.style === 'string' && merged.style ? `${merged.style};` : ''
    merged.style = `${existing}--ds-ol-start:${start}`
    return ['ol', merged, 0]
  },
})
