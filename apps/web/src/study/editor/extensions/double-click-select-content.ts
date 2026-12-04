import { Extension } from '@tiptap/core'
import { Plugin, PluginKey, TextSelection } from '@tiptap/pm/state'
import type { EditorView } from '@tiptap/pm/view'
import { computeLeaves, type Leaf } from './slate-leaf-decorations'

/**
 * Finds the leaf (see slate-leaf-decorations.ts) a document position falls
 * inside, if any. Exported bare so the double-click behavior below is
 * testable without simulating a real DOM double-click event.
 */
export function leafAt(doc: Parameters<typeof computeLeaves>[0], pos: number): Leaf | undefined {
  return computeLeaves(doc).find((leaf) => pos >= leaf.from && pos <= leaf.to)
}

/**
 * Double-clicking inside formatted text (the "bold" in "**bold**") should
 * select just the content, not the delimiter characters flanking it --
 * `**`/`*`/etc. are real, punctuation-adjacent text a browser's native
 * word-boundary algorithm might otherwise fold into the double-click
 * selection, but they aren't "part of the word" from a user's perspective.
 *
 * Only overrides the native double-click when it lands on a content leaf.
 * Every other interaction-drag-select, shift+click, shift+arrow, or
 * double-clicking a delimiter or plain text-is untouched, so extending
 * past the content is still just a normal manual selection away.
 */
export const DoubleClickSelectContent = Extension.create({
  name: 'doubleClickSelectContent',

  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey('doubleClickSelectContent'),
        props: {
          handleDoubleClick(view: EditorView, pos: number) {
            const leaf = leafAt(view.state.doc, pos)
            if (leaf?.kind !== 'content') return false

            view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, leaf.from, leaf.to)))
            return true
          },
        },
      }),
    ]
  },
})
