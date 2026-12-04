import { Mark, mergeAttributes } from '@tiptap/core'
import { createLiveMarkdownRule } from './markdown-live-input-rule'
import { createLiveMarkdownParseHook } from './markdown-live-parse'
import { toggleLiveMarkdownMark } from './markdown-live-toggle'

const DELIMITER = '||'
const spoilerInputRegex = /(?:^|\s)(\|\|(?!\s+\|\|)((?:[^|]+))\|\|(?!\s+\|\|))$/

/**
 * Built the same way as bold-mark.ts etc, not `withMarkdownDelimiter`
 * (markdown-delimiter.ts) like this used to be. That mattered: `||` spans
 * the *whole* `||text||` range including delimiters, same as every other
 * live-markdown mark-but `withMarkdownDelimiter` inserts its own static
 * `||` text and pill background into `renderHTML`'s output *every time
 * renderHTML runs*, and renderHTML runs once per contiguous ProseMirror
 * text-node run under the mark, not once per mark instance. Combined with
 * *any* other mark (bold, italic, ...) that splits its own range into
 * multiple runs-which all of them now do, via their own delimiter text
 * carrying an extra `markdownDelimiter` mark that the content doesn't --
 * spoiler would re-insert its own `||` and pill around *each* of those
 * sub-runs independently: "||**welcome**||" would render (and serialize)
 * as "||**||" + "||welcome||" + "||**||", not one spoiler span around the
 * whole thing. Real delimiter text plus `SlateLeafDecorations` computing
 * one flat leaf per actual mark-set change is what avoids that.
 *
 * `inclusive: false` for the same reason bold-mark.ts sets it: typing right
 * after the closing `||` shouldn't inherit the mark, and if it did, the
 * extended range's edge would no longer read as a literal `||`, tripping
 * markdown-delimiter-integrity.ts's self-healing check and stripping the
 * mark from the whole original range, not just failing to extend.
 */
export const SpoilerMark = Mark.create({
  name: 'spoiler',
  inclusive: false,

  parseHTML() {
    return [{ tag: 'span[data-spoiler]' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['span', mergeAttributes(HTMLAttributes, { 'data-spoiler': '', 'data-slot': 'spoiler' }), 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        // Only takes effect once markdown-it itself knows to parse
        // `||text||` into a `span[data-spoiler]` in the first place, which
        // it doesn't yet-standard markdown-it has no built-in spoiler
        // syntax, and no plugin/token rule has been added for it (unlike,
        // say, the sent-message renderer's own separate `spoilerPlugin`).
        // Loading `||text||` via the `content` prop currently stays literal
        // text rather than becoming a real spoiler mark; this hook is
        // future-proofing for whenever that gap gets closed, not something
        // that does anything today.
        parse: { updateDOM: createLiveMarkdownParseHook('span[data-spoiler]', DELIMITER) },
      },
    }
  },

  addInputRules() {
    return [
      createLiveMarkdownRule(
        spoilerInputRegex,
        this.type,
        this.editor.schema.marks.markdownDelimiter,
        DELIMITER.length,
      ),
    ]
  },

  addCommands() {
    return {
      toggleSpoiler: () => toggleLiveMarkdownMark(this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER),
    }
  },
})

declare module '@tiptap/core' {
  interface Commands<ReturnType> {
    spoiler: { toggleSpoiler: () => ReturnType }
  }
}
