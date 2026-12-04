import { Extension } from '@tiptap/core'
import type { MarkType, Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'

// Whole fence typed on one line, no language: "```content```"-content
// can't itself contain a backtick, same restriction inline code's own
// delimiter has. No language possible here: there's no unambiguous way to
// tell a language prefix apart from content that happens to start with the
// same letters on a single line.
const INLINE_FENCE_RE = /^```([^`\n]+)```$/
// An opening fence *alone* on its line, with an optional language ident
// straight after-nothing else allowed on that line, so a stray "```"
// typed mid-sentence doesn't get mistaken for one. Exported for
// code-fence-provisional.ts, which recognizes the same opening shape before
// any closing fence exists yet.
export const OPEN_FENCE_RE = /^```([a-zA-Z0-9_+-]*)$/
// A closing fence alone on its own line-tolerating one stray trailing
// backslash (`` ```\ ``), not just bare "```". A trailing backslash right
// after a closing fence is exactly the shape a hard-break-escape artifact
// takes (see hard-break-node.ts's own fix for *producing* this correctly --
// this is the reading side, for content that already has one baked in from
// elsewhere: pasted text, or a message sent before that fix existed and now
// being edited). Treating it as noise rather than disqualifying the line
// means a fence heals back to closed instead of staying broken forever.
const CLOSE_FENCE_RE = /^```\\?$/
// A closing fence glued onto the end of the last content line-the user
// typed (or pasted) the last bit of code and the closing ``` immediately
// after it, with no Shift+Enter in between. Unlike the opening fence (where
// trailing content is ambiguous with a language identifier), a *closing*
// fence has nothing ambiguous about it: whatever precedes the final ``` on
// that line is unambiguously more code, not part of the delimiter. `.*` is
// greedy, so a line containing its own literal backtick pairs (e.g. code
// that itself prints `` `foo` ``) still resolves to the *last* three
// backticks on the line as the real closing fence.
const CLOSE_FENCE_TRAILING_RE = /^(.*)```$/

export type Line = { text: string; from: number; to: number }

/**
 * Splits one paragraph's content into "lines" at its `hardBreak` children --
 * this composer's chat mode binds plain Enter to *sending* the message
 * (`ChatEnterKeymap`), so a multi-line code fence the user types (opening
 * fence, Shift+Enter, code, Shift+Enter, closing fence) never produces
 * separate paragraph nodes the way it would in a plain-Enter-means-newline
 * editor-it's one paragraph with `hardBreak`s in it. Position tracking
 * matters here (not just the text) so the caller can turn a matched line
 * straight into a doc position range to mark. Exported for
 * code-fence-provisional.ts, which needs the same line breakdown for a
 * paragraph that only has an opening fence so far.
 */
export function paragraphLines(paragraph: ProseMirrorNode, paragraphPos: number): Line[] {
  const lines: Line[] = []
  let lineStart = paragraphPos + 1
  let lineText = ''
  let childPos = paragraphPos + 1

  paragraph.forEach((child) => {
    if (child.type.name === 'hardBreak') {
      lines.push({ text: lineText, from: lineStart, to: childPos })
      lineStart = childPos + child.nodeSize
      lineText = ''
    } else if (child.isText) {
      lineText += child.text ?? ''
    }
    childPos += child.nodeSize
  })
  lines.push({ text: lineText, from: lineStart, to: childPos })

  return lines
}

export type Target = {
  /** The whole matched span, delimiters and content included-gets the `codeFence` mark. */
  wholeFrom: number
  wholeTo: number
  /** The opening three backticks only-gets `markdownDelimiter` on top of `codeFence`. The language identifier (if any) sits in `[openTo, firstLineEnd)` and deliberately does *not* get a delimiter range, so it renders unmuted. */
  openFrom: number
  openTo: number
  /** The closing three backticks-same treatment as `openFrom`/`openTo`. */
  closeFrom: number
  closeTo: number
  /** Language identifier from the opening fence line (`"ts"` in "```ts"), or `""` when there is none / it's the language-less single-line shape. */
  lang: string
  /** The fence's content lines only-opening/closing fence lines excluded-with their real doc positions, ready for `code-fence-highlight.ts` to run `lowlight` over. */
  contentLines: Line[]
  /**
   * Position of a stray trailing backslash right after this fence's closing
   * ``` (see `CLOSE_FENCE_RE`), if the line closing it had one-`null`
   * otherwise. A real CommonMark parser doesn't tolerate this the way this
   * mark's own recognition does (a plain `\` isn't whitespace, so a
   * standards-compliant reader-including this app's own sent-message
   * renderer-would refuse to treat that line as a valid close at all,
   * and swallow everything after it into one unterminated fence). Marking
   * it here lets `CodeFenceIntegrity` delete the character outright rather
   * than just rendering around it, so what actually gets sent is a fence
   * that closes for *everyone*, not just this composer.
   */
  staleBackslashAt: number | null
}

type Close = { closeFrom: number; closeTo: number; staleBackslashAt: number | null }

/**
 * Does this one line close a fence-either alone (the line *is* "```",
 * nothing else) or glued onto the end of whatever code was typed right
 * before it on that same line (Shift+Enter, code, closing ``` with no
 * further line break)? Checked uniformly against every line after an
 * opening, not just the paragraph's last one: gluing the close onto the
 * current line and then continuing to type further lines afterward (a
 * blank line, more prose, ...) is an easy, common thing to do, and none of
 * that later content should un-close a fence that already read as complete
 * the moment it was typed.
 */
function findLineClose(line: Line): Close | null {
  if (CLOSE_FENCE_RE.test(line.text)) {
    const staleBackslashAt = line.text.endsWith('\\') ? line.to - 1 : null
    return { closeFrom: line.from, closeTo: line.to, staleBackslashAt }
  }
  const trailing = CLOSE_FENCE_TRAILING_RE.exec(line.text)
  if (trailing?.[1]) return { closeFrom: line.to - 3, closeTo: line.to, staleBackslashAt: null }
  return null
}

export type Provisional = {
  openFrom: number
  openTo: number
  /** End of the opening line itself (right before its `hardBreak`)-the language identifier sits in `[openTo, openLineTo)`. */
  openLineTo: number
  lang: string
  /** Everything after the opening line, to the end of the paragraph-still being typed, no closing fence yet. */
  contentLines: Line[]
}

type ScanResult = { matches: Target[]; provisional: Provisional | null }

/**
 * The one place that actually walks a paragraph's lines looking for fences --
 * every other export in this file is a thin wrapper around it, so the
 * scanning logic (and its edge cases) only exists once.
 *
 * A fence's opening line can be *any* line in the paragraph, not just the
 * first: "some text" + Shift+Enter + "```ts" + ... is exactly as valid as a
 * fence starting the paragraph outright, since Shift+Enter never starts a
 * new paragraph in this composer's chat mode-a fence "in the middle of"
 * other text is still just one more line within the same paragraph. Once a
 * complete fence is found, scanning resumes right after its closing line, so
 * a paragraph can contain more than one fence, with ordinary text before,
 * between, or after them.
 *
 * The closing fence for a given opening is whichever line closes it *first*
 * (`findLineClose`-either alone, or glued onto the end of that line's own
 * content), regardless of what's typed on any line after it. A content line
 * that merely *contains* its own trailing "```" (e.g. an example inside a
 * comment) can in principle be mistaken for a premature close-a
 * real but rare tradeoff against the much more common case this favors:
 * gluing the closing fence onto the last line of code and then continuing to
 * type further lines (a blank line, more prose, ...) afterward, which is an
 * easy, unremarkable thing to do and shouldn't retroactively un-close a
 * fence that already read as complete the moment it was typed.
 *
 * An opening with no closing found at all becomes the scan's `provisional`
 * result (if it has at least one line of content after it) and ends the
 * scan there-nothing past a still-open fence can be a *new*, separate
 * fence until this one resolves one way or the other.
 */
function scanFences(lines: Line[]): ScanResult {
  const matches: Target[] = []
  let i = 0

  while (i < lines.length) {
    const line = lines[i]
    if (!line) {
      i += 1
      continue
    }

    if (INLINE_FENCE_RE.test(line.text)) {
      matches.push({
        wholeFrom: line.from,
        wholeTo: line.to,
        openFrom: line.from,
        openTo: line.from + 3,
        closeFrom: line.to - 3,
        closeTo: line.to,
        lang: '',
        contentLines: [{ text: line.text.slice(3, -3), from: line.from + 3, to: line.to - 3 }],
        staleBackslashAt: null,
      })
      i += 1
      continue
    }

    if (!OPEN_FENCE_RE.test(line.text)) {
      i += 1
      continue
    }

    let close: Close | null = null
    let closeIndex = -1
    for (let j = i + 1; j < lines.length; j++) {
      const candidate = lines[j]
      const found = candidate && findLineClose(candidate)
      if (found) {
        close = found
        closeIndex = j
        break
      }
    }

    if (!close) {
      const provisional =
        i < lines.length - 1
          ? {
              openFrom: line.from,
              openTo: line.from + 3,
              openLineTo: line.to,
              lang: line.text.slice(3),
              contentLines: lines.slice(i + 1),
            }
          : null
      return { matches, provisional }
    }

    const contentLines: Line[] = []
    for (let k = i + 1; k < closeIndex; k++) {
      const contentLine = lines[k]
      if (contentLine) contentLines.push(contentLine)
    }
    const closeLine = lines[closeIndex]
    // The closing fence's own glued-on prefix is real code, not delimiter --
    // include it so it gets highlighted like the rest, instead of silently
    // dropping the last bit of code just because it shares a line with "```".
    if (closeLine && close.closeFrom > closeLine.from) {
      contentLines.push({
        text: closeLine.text.slice(0, close.closeFrom - closeLine.from),
        from: closeLine.from,
        to: close.closeFrom,
      })
    }

    matches.push({
      wholeFrom: line.from,
      wholeTo: close.closeTo,
      openFrom: line.from,
      openTo: line.from + 3,
      closeFrom: close.closeFrom,
      closeTo: close.closeTo,
      lang: line.text.slice(3),
      contentLines,
      staleBackslashAt: close.staleBackslashAt,
    })
    i = closeIndex + 1
  }

  return { matches, provisional: null }
}

/** Every complete fence in this paragraph, in document order-see `scanFences`. Used by `CodeFenceIntegrity` (to mark each one) and `code-fence-highlight.ts` (to highlight each one's content). */
export function findFenceMatches(paragraph: ProseMirrorNode, paragraphPos: number): Target[] {
  return scanFences(paragraphLines(paragraph, paragraphPos)).matches
}

/** The still-open fence at the end of this paragraph, if any-see `scanFences`. Used by `code-fence-provisional.ts`; already accounts for any complete fences earlier in the same paragraph. */
export function findProvisional(paragraph: ProseMirrorNode, paragraphPos: number): Provisional | null {
  return scanFences(paragraphLines(paragraph, paragraphPos)).provisional
}

/** True only if `markType` covers *every* inline position in `[from, to)`-text and leaf nodes (`hardBreak`) alike, unlike a plain text-only check, since a fence's content lines are real `hardBreak`-separated text and the break itself needs the mark too. */
function rangeFullyHasMark(doc: ProseMirrorNode, from: number, to: number, markType: MarkType): boolean {
  let full = true
  doc.nodesBetween(from, to, (node) => {
    if (!full) return false
    if (node.isInline && !markType.isInSet(node.marks)) full = false
    return full
  })
  return full
}

/** Every maximal contiguous run of `markType` within `paragraph`'s own children-used to find stale `codeFence` marks left over once a once-valid fence no longer reads as one (a backtick got deleted, a hardBreak got merged away, ...), or once sitting outside every currently-recognized fence in the paragraph. */
function findMarkedRuns(
  paragraph: ProseMirrorNode,
  paragraphPos: number,
  markType: MarkType,
): { from: number; to: number }[] {
  const runs: { from: number; to: number }[] = []
  let current: { from: number; to: number } | null = null
  let pos = paragraphPos + 1

  paragraph.forEach((child) => {
    const hasMark = child.isInline && markType.isInSet(child.marks)
    if (hasMark) {
      if (current) current.to = pos + child.nodeSize
      else current = { from: pos, to: pos + child.nodeSize }
    } else if (current) {
      runs.push(current)
      current = null
    }
    pos += child.nodeSize
  })
  if (current) runs.push(current)

  return runs
}

/**
 * Keeps a code fence's marks reactive to its literal backtick text, the
 * same way `MarkdownDelimiterIntegrity` does for bold/italic/underline/
 * strike/code/spoiler-except `codeFence` can't reuse that extension's
 * `DELIMITERS`-map machinery, which scans a textblock's flattened
 * `textContent` and assumes a single-line match: a fence's content spans
 * `hardBreak`s that `textContent` silently drops, so text offsets computed
 * that way would no longer line up with real doc positions past the first
 * line. This re-derives the same two reactive directions directly from
 * paragraph/line structure instead:
 * - Every complete fence found in a paragraph (`findFenceMatches`, there can
 *   be more than one) that isn't fully marked yet-typing a closing fence,
 *   editing text that happens to complete the pattern, paste, undo/redo --
 *   gets `codeFence` applied across its whole span and `markdownDelimiter`
 *   applied to just its two three-backtick runs (never the language
 *   identifier between them, so it stays unmuted).
 * - Any `codeFence` mark found *outside* every currently-recognized fence in
 *   a paragraph-a fence backtick got backspaced out, a line got merged
 *   into another, or (now that a fence's own closing line no longer has to
 *   be the paragraph's last one) text was typed after a fence that's since
 *   changed shape-gets stripped back off, same as bold/italic
 *   self-healing when *their* delimiters break.
 */
export const CodeFenceIntegrity = Extension.create({
  name: 'codeFenceIntegrity',

  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey('codeFenceIntegrity'),
        appendTransaction(transactions, _oldState, newState) {
          if (!transactions.some((transaction) => transaction.docChanged)) return null

          const codeFenceType = newState.schema.marks.codeFence
          const delimiterType = newState.schema.marks.markdownDelimiter
          if (!codeFenceType || !delimiterType) return null

          const { tr } = newState

          // Heal away any stray trailing backslash on a closing fence first
          // (see `CLOSE_FENCE_RE`/`Target.staleBackslashAt`), deleting the
          // character outright rather than just rendering around it-a
          // real CommonMark parser (the sent-message renderer included)
          // won't accept it as part of a valid close either way, so leaving
          // it in place would still send a broken fence even though this
          // composer itself displays it as fine. Applied back-to-front so
          // each deletion doesn't shift the position of ones already
          // queued. Returns immediately: the deletion below is itself a
          // doc-changing transaction, so this same plugin runs again right
          // after against the now-clean text, same as any other pass.
          const staleBackslashes: number[] = []
          newState.doc.forEach((node, pos) => {
            if (node.type.name !== 'paragraph') return
            for (const target of findFenceMatches(node, pos)) {
              if (target.staleBackslashAt !== null) staleBackslashes.push(target.staleBackslashAt)
            }
          })
          if (staleBackslashes.length > 0) {
            for (const at of staleBackslashes.sort((a, b) => b - a)) {
              tr.delete(at, at + 1)
            }
            return tr
          }

          let changed = false

          newState.doc.forEach((node, pos) => {
            if (node.type.name !== 'paragraph') return

            const matches = findFenceMatches(node, pos)

            for (const target of matches) {
              const needsFix =
                !rangeFullyHasMark(tr.doc, target.wholeFrom, target.wholeTo, codeFenceType) ||
                !rangeFullyHasMark(tr.doc, target.openFrom, target.openTo, delimiterType) ||
                !rangeFullyHasMark(tr.doc, target.closeFrom, target.closeTo, delimiterType)

              if (needsFix) {
                tr.addMark(target.wholeFrom, target.wholeTo, codeFenceType.create())
                tr.addMark(target.openFrom, target.openTo, delimiterType.create())
                tr.addMark(target.closeFrom, target.closeTo, delimiterType.create())
                changed = true
              }
            }

            // Strip any codeFence mark sitting outside every match found
            // above-text before the first fence, between two fences, or
            // after the last one, none of which is code.
            for (const run of findMarkedRuns(node, pos, codeFenceType)) {
              const coveredByAMatch = matches.some((target) => run.from >= target.wholeFrom && run.to <= target.wholeTo)
              if (!coveredByAMatch) {
                tr.removeMark(run.from, run.to, codeFenceType)
                changed = true
              }
            }
          })

          return changed ? tr : null
        },
      }),
    ]
  },
})
