import { Extension } from '@tiptap/core'
import type { MarkType, Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'

// Every mark this system knows how to live-toggle, paired with its
// delimiter-kept here rather than imported from each mark file since
// this needs the (markName, delimiter) pairing as plain data, not the mark
// extensions themselves.
const DELIMITERS: Record<string, string> = {
  bold: '**',
  italic: '*',
  underline: '__',
  strike: '~~',
  code: '`',
  spoiler: '||',
}

type Range = { from: number; to: number }

/**
 * Finds every maximal contiguous range, for every mark in `DELIMITERS`,
 * whose delimiter has drifted out of sync with the text-typically
 * because a delimiter character got deleted (backspacing one `*` out of a
 * closing `**` leaves the mark applied to text that no longer reads as
 * valid bold).
 *
 * Checking the literal characters alone (`textBetween(...) === delimiter`)
 * isn't enough once marks nest: say italic (delimiter `*`) wraps bold
 * (`**`) wraps content, as `*` + `**` + `text` + `**` + `*`, and one
 * character gets deleted from *italic's own* opening `*`, leaving
 * `**` + `**` + `text` + `**` + `*` (now `****text***`). Italic's active
 * range still starts with bold's own `**`, whose first character is
 * coincidentally also `*`-a plain string check would see italic's
 * 1-character opening delimiter as intact and never flag it, leaving a
 * broken italic mark draped over text that no longer reads as `*...*`
 * anywhere. `textOffset === 0` at `range.from + delimiter.length` checks
 * that the delimiter is also its *own* distinct text-node run (ProseMirror
 * splits text wherever its mark set changes, so a genuine N-character
 * delimiter for this specific mark ends exactly at a node boundary) --
 * bold's `**` here is one 2-character node, so requiring a node boundary
 * exactly 1 character in (italic's own delimiter length) correctly fails,
 * where the plain substring check didn't.
 */
function findBrokenRanges(doc: ProseMirrorNode): Map<string, Range[]> {
  const open = new Map<string, Range>()
  const broken = new Map<string, Range[]>()

  const closeIfBroken = (markName: string, range: Range) => {
    const delimiter = DELIMITERS[markName]
    const opens =
      doc.textBetween(range.from, range.from + delimiter.length) === delimiter &&
      doc.resolve(range.from + delimiter.length).textOffset === 0
    const closes =
      doc.textBetween(range.to - delimiter.length, range.to) === delimiter &&
      doc.resolve(range.to - delimiter.length).textOffset === 0
    if (opens && closes && range.to - range.from >= delimiter.length * 2) return
    const list = broken.get(markName)
    if (list) list.push(range)
    else broken.set(markName, [range])
  }

  const closeAllOpen = () => {
    for (const [markName, range] of open) closeIfBroken(markName, range)
    open.clear()
  }

  doc.descendants((node, pos) => {
    if (!node.isText) {
      closeAllOpen()
      return true
    }

    const active = new Set(node.marks.map((mark) => mark.type.name).filter((name) => name in DELIMITERS))
    for (const [markName, range] of open) {
      if (!active.has(markName)) {
        closeIfBroken(markName, range)
        open.delete(markName)
      }
    }

    const to = pos + node.nodeSize
    for (const markName of active) {
      const range = open.get(markName)
      if (range) range.to = to
      else open.set(markName, { from: pos, to })
    }

    return false
  })
  closeAllOpen()

  return broken
}

/**
 * True only if `[pos, pos + delimiter.length)` reads as `delimiter` *and*
 * both ends land on a real node boundary (`textOffset === 0`)-the same
 * structural check `findBrokenRanges` uses, just run against raw text
 * instead of an already-applied mark's range. A plain substring search
 * alone can't tell italic's own `*` apart from a slice of bold's `**`:
 * `***text***` contains a `*...*` substring match starting one character in
 * (`**text**`, ignoring the true outer/inner boundary), but that match's
 * "closing" character sits *inside* bold's own 2-character delimiter node,
 * not at its edge, so the node-boundary check on that candidate fails --
 * exactly where plain lookaround regex couldn't disambiguate.
 */
function isCleanDelimiterAt(doc: ProseMirrorNode, pos: number, delimiter: string): boolean {
  return (
    doc.textBetween(pos, pos + delimiter.length) === delimiter &&
    doc.resolve(pos).textOffset === 0 &&
    doc.resolve(pos + delimiter.length).textOffset === 0
  )
}

/**
 * Scans `text` (a single textblock's flattened content, starting at doc
 * position `blockPos + 1`) for every occurrence of `delimiter` that is also
 * a clean, node-boundary-aligned run (see `isCleanDelimiterAt`), returning
 * their doc positions left to right. A match that fails the structural
 * check only rules out *that* starting offset-the scan resumes one
 * character later rather than skipping the whole delimiter length, so an
 * earlier false match (e.g. starting inside a longer run of the same
 * character) doesn't hide a real one right next to it.
 */
function findCleanDelimiterPositions(
  doc: ProseMirrorNode,
  blockPos: number,
  text: string,
  delimiter: string,
): number[] {
  const positions: number[] = []
  let searchFrom = 0
  for (;;) {
    const idx = text.indexOf(delimiter, searchFrom)
    if (idx === -1) break
    const docPos = blockPos + 1 + idx
    if (isCleanDelimiterAt(doc, docPos, delimiter)) {
      positions.push(docPos)
      searchFrom = idx + delimiter.length
    } else {
      searchFrom = idx + 1
    }
  }
  return positions
}

/** True only if `markType` covers *every* character in `[from, to)`, not just some of it. */
function rangeFullyHasMark(doc: ProseMirrorNode, from: number, to: number, markType: MarkType): boolean {
  let full = true
  doc.nodesBetween(from, to, (node) => {
    if (!full || !node.isText) return full
    if (!markType.isInSet(node.marks)) full = false
    return full
  })
  return full
}

type Repair = { markType: MarkType; from: number; to: number; delimiterLength: number }

/**
 * Finds every textblock-local, structurally clean delimiter pair (see
 * `findCleanDelimiterPositions`) that isn't *fully* covered by its own mark
 * yet, and needs that mark (re-)applied across the whole matched span
 * (delimiters included, matching how typing the pattern fresh applies it).
 *
 * This is the direction `InputRule`-based live typing structurally can't
 * cover: ProseMirror's input rules only ever match text *before* the
 * cursor, ending exactly at the position just typed-fine for typing a
 * pattern's closing character, but ordinary text editing doesn't always
 * "complete" a pattern that way. Deleting an *opening* delimiter and then
 * retyping it is completing the pattern by typing its first character,
 * with the rest of the (already valid) pattern sitting after the cursor
 *-input rules never see that. Scanning the literal text after every
 * edit and reapplying whatever pattern it now spells out, regardless of
 * *how* it got that way, covers typing in the middle, retyping a deleted
 * character anywhere in the run, pasting, and undo/redo alike.
 */
function findRepairableRanges(doc: ProseMirrorNode, schema: { marks: Record<string, MarkType> }): Repair[] {
  const repairs: Repair[] = []

  doc.descendants((node, pos) => {
    if (!node.isTextblock) return true

    const text = node.textContent
    for (const [name, delimiter] of Object.entries(DELIMITERS)) {
      const markType = schema.marks[name]
      if (!markType) continue

      const positions = findCleanDelimiterPositions(doc, pos, text, delimiter)
      // Pair up clean delimiter runs left to right: 1st opens/2nd closes the
      // first span, 3rd opens/4th closes the next, and so on-same
      // sequential pairing `findBrokenRanges` relies on for multiple
      // same-mark spans in one block.
      for (let i = 0; i + 1 < positions.length; i += 2) {
        const openPos = positions[i]
        const closePos = positions[i + 1]
        if (openPos === undefined || closePos === undefined) continue
        const from = openPos
        const to = closePos + delimiter.length
        if (to - from < delimiter.length * 2) continue
        if (!rangeFullyHasMark(doc, from, to, markType)) {
          repairs.push({ markType, from, to, delimiterLength: delimiter.length })
        }
      }
    }

    return false
  })

  return repairs
}

/**
 * Makes formatting reactive to the literal delimiter text instead of a
 * mark that, once applied, just sits there regardless of later edits, in
 * both directions:
 * - Typing `**text**` and then backspacing one of the closing `*`s should
 *   turn bold off immediately-the same outcome as never having completed
 *   the pattern in the first place-rather than leaving a bold mark
 *   draped over text that no longer reads as `**...**` (`findBrokenRanges`).
 * - Deleting a delimiter character and then retyping it-anywhere in the
 *   run, not just as the very last character typed-should turn the
 *   formatting back on, the same as if it had never broken
 *   (`findRepairableRanges`).
 */
export const MarkdownDelimiterIntegrity = Extension.create({
  name: 'markdownDelimiterIntegrity',

  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey('markdownDelimiterIntegrity'),
        appendTransaction(transactions, _oldState, newState) {
          if (!transactions.some((transaction) => transaction.docChanged)) return null

          const { tr } = newState
          let changed = false

          for (const [markName, ranges] of findBrokenRanges(tr.doc)) {
            const markType = newState.schema.marks[markName]
            if (!markType) continue
            for (const range of ranges) {
              tr.removeMark(range.from, range.to, markType)
              changed = true
            }
          }

          const markdownDelimiterType = newState.schema.marks.markdownDelimiter
          for (const { markType, from, to, delimiterLength } of findRepairableRanges(tr.doc, newState.schema)) {
            tr.addMark(from, to, markType.create())
            if (markdownDelimiterType) {
              tr.addMark(from, from + delimiterLength, markdownDelimiterType.create())
              tr.addMark(to - delimiterLength, to, markdownDelimiterType.create())
            }
            changed = true
          }

          return changed ? tr : null
        },
      }),
    ]
  },
})
