import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

const BACKTICK_RUN_RE = /`+/g

// Marks that already own a backtick run's styling once it's confirmed --
// `code` (inline, complete) and `codeFence` (a complete fence, see
// code-fence-integrity.ts) via `slate-leaf-decorations.ts`'s own
// delimiter treatment, plus the shared `markdownDelimiter` tag both of
// those stack on top of the actual backtick characters. A live preview
// only makes sense for backticks that *aren't* part of a confirmed
// construct yet-once one of these marks lands, this plugin steps aside
// and `SlateLeafDecorations` takes over, seamlessly (same class, see
// `LIVE_DELIMITER_CLASS` below).
const OWNED_MARK_NAMES = new Set(['code', 'codeFence', 'markdownDelimiter'])

// Matches `slate-leaf-decorations.ts`'s own muted-delimiter treatment
// (`text-muted` plus its `CODE_FENCE` class)-a preview of exactly what
// these characters will look like once they're actually part of a
// confirmed fence or inline code span, not a visual style of its own.
const LIVE_DELIMITER_CLASS = 'text-muted font-mono text-[13.6px]!'
// A valid delimiter is never more than three backticks long (a fence's own
// three)-a fourth or later backtick in the same run can't still be
// "becoming" a delimiter, so it renders as ordinary text instead of
// inheriting the first three characters' muted/mono look.
const EXCESS_CLASS = 'text-accent'

function buildLivePreviewDecorations(doc: ProseMirrorNode): DecorationSet {
  const decorations: Decoration[] = []

  doc.descendants((node, pos) => {
    if (!node.isText) return true
    if (node.marks.some((mark) => OWNED_MARK_NAMES.has(mark.type.name))) return false

    const text = node.text ?? ''
    for (const match of text.matchAll(BACKTICK_RUN_RE)) {
      const runStart = pos + (match.index ?? 0)
      const runEnd = runStart + match[0].length
      const delimiterEnd = Math.min(runStart + 3, runEnd)

      decorations.push(Decoration.inline(runStart, delimiterEnd, { class: LIVE_DELIMITER_CLASS }))
      if (delimiterEnd < runEnd) {
        decorations.push(Decoration.inline(delimiterEnd, runEnd, { class: EXCESS_CLASS }))
      }
    }

    return false
  })

  return DecorationSet.create(doc, decorations)
}

export const codeFenceLivePreviewKey = new PluginKey<DecorationSet>('codeFenceLivePreview')

/**
 * Mutes a run of backtick characters live, character by character, as soon
 * as each one is typed-unlike every other formatting mark in this
 * composer (bold/italic/spoiler/inline code/a complete fence), which only
 * light up once their closing delimiter lands. A single ` isn't visually
 * distinguishable yet from the start of inline code or the start of a
 * fence, so this previews "this is turning into *some* kind of delimiter"
 * rather than committing to either-the real `code`/`codeFence` marks
 * (CodeMark/CodeFenceMark) still only apply once their own pattern
 * actually completes; this plugin never creates document state, only a
 * decoration that disappears the instant a real mark takes over the same
 * characters (see `OWNED_MARK_NAMES`).
 *
 * Capped at three characters per consecutive run: a fourth backtick typed
 * right after three already-muted ones can't extend a valid delimiter (the
 * longest one that exists here, a fence's ` ``` `, is exactly three), so it
 * renders as plain text instead of continuing to look like part of a
 * forming delimiter. This is purely cosmetic-it doesn't relax
 * `code-fence-integrity.ts`'s own strict "exactly three" requirement for
 * where a real fence is allowed to open or close.
 */
export const CodeFenceLivePreview = Extension.create({
  name: 'codeFenceLivePreview',

  addProseMirrorPlugins() {
    const key = codeFenceLivePreviewKey
    return [
      new Plugin({
        key,
        state: {
          init: (_, { doc }) => buildLivePreviewDecorations(doc),
          apply: (tr, decorations) => (tr.docChanged ? buildLivePreviewDecorations(tr.doc) : decorations),
        },
        props: { decorations: (state) => key.getState(state) },
      }),
    ]
  },
})
