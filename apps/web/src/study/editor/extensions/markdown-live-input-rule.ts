import { InputRule } from '@tiptap/core'
import type { MarkType } from '@tiptap/pm/model'

/**
 * Live-typing input rule for a symmetric markdown delimiter (e.g.
 * `**text**`, `~~text~~`). Unlike tiptap's own `markInputRule`, this does
 * *not* delete the delimiter characters and replace them with plain marked
 * text-it applies `markType` across the *whole* matched run, delimiters
 * included, and additionally tags just the delimiter characters with
 * `delimiterMarkType` (see markdown-delimiter-mark.ts) for the muted-color
 * styling. The delimiters stay real, visible, individually-backspacable text.
 *
 * `find` must capture the full delimited run (including delimiters) as
 * group 1-e.g. bold's `/(?:^|\s)(\*\*(?!\s+\*\*)((?:[^*]+))\*\*(?!\s+\*\*))$/`,
 * the same shape tiptap's own Bold/Italic/Strike extensions use internally.
 */
export function createLiveMarkdownRule(
  find: RegExp,
  markType: MarkType,
  delimiterMarkType: MarkType,
  delimiterLength: number,
) {
  return new InputRule({
    find,
    handler: ({ state, range, match }) => {
      const fullMatch = match[1]
      if (!fullMatch) return

      const { tr } = state
      const startSpaces = match[0].search(/\S/)
      const start = range.from + startSpaces
      const end = start + fullMatch.length

      // `range.to` is the cursor position *before* the just-typed character
      // lands-tiptap matches input rules against a string concatenation
      // of the existing text plus the pending keystroke, but that keystroke
      // isn't actually in the document yet. Replacing [start, range.to)
      // with the full matched text is what actually inserts it, rather than
      // just applying marks over a range that's one character short.
      tr.insertText(fullMatch, start, range.to)
      tr.addMark(start, end, markType.create())
      tr.addMark(start, start + delimiterLength, delimiterMarkType.create())
      tr.addMark(end - delimiterLength, end, delimiterMarkType.create())
      tr.removeStoredMark(markType)
      tr.removeStoredMark(delimiterMarkType)
    },
  })
}
