import { type CommandProps, getMarkRange } from '@tiptap/core'
import type { MarkType } from '@tiptap/pm/model'
import { TextSelection } from '@tiptap/pm/state'

/**
 * Toolbar/keyboard-shortcut counterpart to `createLiveMarkdownRule` (same
 * file's sibling `markdown-live-input-rule.ts`): applying the mark to a
 * plain selection inserts the literal delimiter characters around it
 * (rather than an invisible mark), so a toolbar click and typing the
 * delimiters by hand produce the same on-the-wire text.
 *
 * Un-toggling finds the mark's true boundaries via `getMarkRange`-which
 * can extend past the current selection, e.g. the cursor merely sitting
 * somewhere inside "**bold text**" with nothing selected-and, if that
 * range still reads as `${delimiter}...${delimiter}` at its edges, deletes
 * the delimiter characters outright rather than leaving them behind as
 * orphaned plain text. If the edges aren't clean (e.g. a delimiter
 * character got backspaced away independently, leaving the mark
 * orphaned), falls back to just stripping the marks.
 */
export function toggleLiveMarkdownMark(markType: MarkType, delimiterMarkType: MarkType, delimiter: string) {
  return ({ tr, state, dispatch, editor }: CommandProps) => {
    const { from, to, empty } = state.selection
    if (empty) return false

    if (editor.isActive(markType.name)) {
      const range = getMarkRange(state.selection.$from, markType) ?? getMarkRange(state.selection.$to, markType)
      if (!range) return false
      const { from: start, to: end } = range

      const opensWithDelimiter = state.doc.textBetween(start, start + delimiter.length) === delimiter
      const closesWithDelimiter = state.doc.textBetween(end - delimiter.length, end) === delimiter

      if (dispatch) {
        if (opensWithDelimiter && closesWithDelimiter && end - start >= delimiter.length * 2) {
          tr.delete(end - delimiter.length, end)
          tr.delete(start, start + delimiter.length)
          const contentEnd = end - delimiter.length * 2
          tr.removeMark(start, contentEnd, markType)
          // Re-select the plain content that's left, not wherever a
          // collapsed cursor would otherwise default to-toggling a
          // second/third mark off the *same* selection right after this one
          // (stacking formats via the toolbar, no reselecting by hand in
          // between) needs a still-valid, still-non-empty selection over
          // the same logical text to operate on next, in *this*
          // transaction's document, not the pre-toggle one.
          tr.setSelection(TextSelection.create(tr.doc, start, contentEnd))
        } else {
          tr.removeMark(start, end, markType).removeMark(start, end, delimiterMarkType)
          tr.setSelection(TextSelection.create(tr.doc, start, end))
        }
      }
      return true
    }

    if (dispatch) {
      const text = state.doc.textBetween(from, to)
      tr.insertText(`${delimiter}${text}${delimiter}`, from, to)
      const end = from + delimiter.length + text.length + delimiter.length
      tr.addMark(from, end, markType.create())
      tr.addMark(from, from + delimiter.length, delimiterMarkType.create())
      tr.addMark(end - delimiter.length, end, delimiterMarkType.create())
      // Same reasoning as the un-toggle branch above: `insertText` would
      // otherwise leave a collapsed cursor after the inserted text, and
      // stacking a second format on the same selection (bold, then-while
      // still "selected" as far as the user's concerned-italic) needs a
      // real selection to still be there afterward. Select just the
      // content, not the delimiters-a cleaner-looking highlight than
      // having the freshly-typed `**` sit inside the selection too, and
      // consistent with double-click-select-content.ts's same content-only
      // selection rule.
      tr.setSelection(TextSelection.create(tr.doc, from + delimiter.length, end - delimiter.length))
    }
    return true
  }
}
