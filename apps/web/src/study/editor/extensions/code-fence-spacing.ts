import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import { findFenceMatches } from './code-fence-integrity'

const SPACER_HEIGHT = 'block h-3'

function spacerWidget(): HTMLElement {
  const el = document.createElement('span')
  el.className = SPACER_HEIGHT
  el.setAttribute('data-slot', 'code-fence-spacer')
  return el
}

/**
 * Gives a fence some breathing room from ordinary text sharing its
 * paragraph-a spacer element before it when something precedes it, one
 * after when something follows. A fence with nothing on either side (the
 * common case: the whole message *is* the fence) gets no decoration at all.
 *
 * Deliberately a `Decoration.widget` (a wholly separate inserted element)
 * rather than an inline decoration adding margin classes to the fence's own
 * text: `code-fence-mark.ts`'s `codeFence` mark renders as multiple
 * `[data-code-fence]` spans, not one-ProseMirror splits marked text into
 * a new DOM node everywhere its mark *set* changes (the delimiter spans
 * carry `markdownDelimiter` on top of `codeFence`, the content in between
 * doesn't), and every one of those spans stays `display: inline` by
 * default. A `margin`/`block` *inline* decoration over the fence's whole
 * range gets split the same way and re-applied inside each of those
 * fragments independently, turning each into its own block-level box
 * stacked vertically-breaking the fence's layout rather than spacing it
 * from its neighbors. A widget sidesteps all of that: it's one extra
 * element inserted at a single position, entirely outside the fence's own
 * marked range, immune to how that range happens to be fragmented.
 */
function buildSpacingDecorations(doc: ProseMirrorNode): DecorationSet {
  const decorations: Decoration[] = []

  doc.forEach((node, pos) => {
    if (node.type.name !== 'paragraph') return
    const contentEnd = pos + node.nodeSize - 1

    for (const target of findFenceMatches(node, pos)) {
      if (target.wholeFrom > pos + 1) {
        decorations.push(Decoration.widget(target.wholeFrom, spacerWidget, { side: -1, marks: [] }))
      }
      if (target.wholeTo < contentEnd) {
        decorations.push(Decoration.widget(target.wholeTo, spacerWidget, { side: 1, marks: [] }))
      }
    }
  })

  return DecorationSet.create(doc, decorations)
}

export const codeFenceSpacingKey = new PluginKey<DecorationSet>('codeFenceSpacing')

export const CodeFenceSpacing = Extension.create({
  name: 'codeFenceSpacing',

  addProseMirrorPlugins() {
    const key = codeFenceSpacingKey
    return [
      new Plugin({
        key,
        state: {
          init: (_, { doc }) => buildSpacingDecorations(doc),
          apply: (tr, decorations) => (tr.docChanged ? buildSpacingDecorations(tr.doc) : decorations),
        },
        props: { decorations: (state) => key.getState(state) },
      }),
    ]
  },
})
