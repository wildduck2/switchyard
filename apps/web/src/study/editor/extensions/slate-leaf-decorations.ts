import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

const FORMATTING_MARKS = ['bold', 'italic', 'underline', 'strike', 'code', 'spoiler', 'codeFence'] as const
type FormattingMark = (typeof FORMATTING_MARKS)[number]

// Every formatting mark's visual treatment on its own *content* leaf. Plain
// Tailwind utilities rather than bespoke classes, matching how the rest of
// the app styles things, and applied as real classes on real elements
// (both `data-slate-leaf` and `data-slate-string`, see `buildLeafDecorations`
// below)-not hidden behind an arbitrary-variant selector, so anything
// here is a normal, inspectable, overridable class.
//
// `code`'s background/size (`CODE_BG`) is shared with its own delimiter
// leaves too (see `DELIMITER_MATCH_CLASS`/`delimiterClass` below)-unlike
// every other mark, a code span reads as one continuous pill, backticks
// included, the same way a `@mention`/`#channel` pill (mention-extensions.ts)
// is one solid background around its whole label rather than a background
// on part of it. No rounding or horizontal padding lives here on the
// content leaf itself: the pill's rounded corners and outer padding belong
// to the delimiter leaves at each end (see `delimiterClass`), so the
// backtick-content-backtick run reads as one unbroken box instead of three
// separately-rounded ones sitting flush against each other.
//
// `text-[13.6px]!` (Tailwind's `!important` modifier): `rich-text-editor.tsx`'s
// `EditorContent` wrapper carries `**:text-base`, which Tailwind compiles to
// a *nested* rule (`:is(& *) { font-size: … } }`) matching every descendant
// directly, not just through inheritance-its compiled selector ends up at
// two class-level components of specificity, beating a single plain utility
// class like `text-[13.6px]` placed directly on the leaf span (see
// markdown-instance.ts's `HEADING_CLASS` comment for the same mechanism).
// Without `!` here, code-inline or fenced-silently rendered at the
// wrapper's 16px instead of 13.6px.
const CODE_BG = 'bg-muted/20 py-0.5 font-mono text-[13.6px]!'

// A code *fence*'s content-unlike inline `code`-deliberately carries
// no background/padding: the composer's design intent (see
// `rich-text-editor.tsx`'s `CodeFenceMark` comment) is for a fenced block to
// read as plain text with syntax-highlight colors sitting inline in the
// message flow, not as a bordered "pill" or "note" sitting apart from it.
// Same mono font and size (and the same `!important` need) as inline
// `code`'s own `CODE_BG` regardless.
const CODE_FENCE = 'font-mono text-[13.6px]!'

const CONTENT_CLASS: Record<FormattingMark, string> = {
  bold: 'font-semibold',
  italic: 'italic',
  underline: 'underline',
  strike: 'line-through',
  code: CODE_BG,
  spoiler: 'rounded-sm bg-forth px-1',
  codeFence: CODE_FENCE,
}

// Delimiter leaves are muted, but otherwise match whichever mark(s) they
// belong to-a bold delimiter still reads as bold, just dimmed; same for
// italic/underline-rather than every delimiter sharing one fixed class
// regardless of what it's actually a delimiter *for*.
//
// `underline` needs `decoration-muted` alongside the matching line class:
// the formatting marks (bold-mark.ts etc.) still render a real `<u>`
// wrapping the *whole* `__text__` range, delimiters included-that's
// what keeps the delimiters as real, backspacable text inside the mark's
// own range-and `text-decoration` painted by that ancestor can't be
// turned off per descendant, only tinted. So rather than fight it, the
// underline stays continuous through the delimiter, just muted-colored for
// the delimiter's own stretch of it.
//
// `strike` is deliberately absent here: unlike underline, strikethrough
// should show *only* on the content, not continue (even muted) across the
// `~~` delimiters. Since a descendant can't turn off a line an ancestor is
// drawing, that means not fighting it *differently*-rich-text.css resets
// `<s>`'s own `text-decoration` to `none` entirely, so the *only* thing
// drawing a strikethrough line at all is the content leaf's own
// `line-through` class below, which-as a leaf decoration wrapping only
// the content range-was never going to reach the delimiters anyway.
//
// `code`'s delimiters carry the *same* `CODE_BG` background as the content
// leaf-see the comment on `CODE_BG` above-rounded only on their own
// outer edge (`rounded-l-sm` on the opening backtick, `rounded-r-sm` on the
// closing one) so the three leaves' backgrounds sit flush and read as one
// pill with rounded ends, not three separately-rounded boxes. Outer padding
// lives here too (`pl-1`/`pr-1`), not on the content leaf, so the pill's
// padding is on its outside edges only, same as any other pill in the app.
const DELIMITER_MATCH_CLASS: Partial<Record<FormattingMark, string>> = {
  bold: CONTENT_CLASS.bold,
  italic: CONTENT_CLASS.italic,
  underline: `${CONTENT_CLASS.underline} decoration-muted`,
  code: CODE_BG,
  // Unlike `code`, no shared background/pill-rounding here-a code
  // *fence*'s three backticks stay muted plain text (`text-muted`, applied
  // unconditionally to every delimiter leaf below), just in the fence's own
  // mono font/size, not a pill segment.
  codeFence: CODE_FENCE,
}

function delimiterClass(active: FormattingMark[], syntax: 'before' | 'after'): string {
  const classes = [
    'text-muted',
    ...active.map((mark) => DELIMITER_MATCH_CLASS[mark]).filter((cls): cls is string => !!cls),
  ]
  if (active.includes('code')) classes.push(syntax === 'before' ? 'rounded-l-sm pl-1' : 'rounded-r-sm pr-1')
  return classes.join(' ')
}

export type Leaf = {
  from: number
  to: number
  kind: 'content' | 'delimiter'
  class: string
  syntax?: 'before' | 'after'
}

function activeFormattingMarks(markNames: Set<string>): FormattingMark[] {
  return FORMATTING_MARKS.filter((name) => markNames.has(name))
}

type RawLeaf = { from: number; to: number; active: FormattingMark[]; isDelimiter: boolean }

/**
 * Computes Slate-style flat "leaves": maximal runs of text where the active
 * mark set doesn't change. ProseMirror already splits text into a new node
 * instance wherever its mark set changes-that's inherent to the schema
 * model-so each text node the walk visits *is* one leaf; there's no need
 * to diff character-by-character.
 *
 * Kept free of decoration/DOM concerns (returns plain data) so it's
 * directly unit-testable against a bare doc; `buildLeafDecorations` below
 * is the thin ProseMirror-facing wrapper around it.
 *
 * Before/after classification for delimiter leaves happens per contiguous
 * "group" (a run of leaves not interrupted by a block/atom boundary), in
 * two passes:
 *
 * 1. Find each mark's *last* occurrence index within the group-its true
 *    closing delimiter. This matters because a delimiter leaf can carry
 *    more than one mark at once (nested formatting shares delimiter
 *    characters, e.g. bold's closing `**` sitting one leaf before italic's
 *    closing `*`): if bold and italic are both "active" on that `**` leaf,
 *    only bold has actually reached its last occurrence there-italic's
 *    closing leaf is still ahead. Closing bold's scope must not also close
 *    italic's, or italic's own later closing delimiter gets misclassified
 *    as an opener.
 * 2. Scan forward with a `seen` set of marks whose *content* leaf has been
 *    passed. A delimiter leaf's marks not yet in `seen` -> opening
 *    ("before"); already in `seen` -> closing ("after")-and only at a
 *    mark's precomputed last-occurrence index does it actually leave
 *    `seen`, per point 1.
 */
export function computeLeaves(doc: ProseMirrorNode): Leaf[] {
  const groups: RawLeaf[][] = []
  let current: RawLeaf[] = []
  const flush = () => {
    if (current.length) groups.push(current)
    current = []
  }

  doc.descendants((node, pos) => {
    if (!node.isText) {
      flush()
      return true
    }

    const markNames = new Set(node.marks.map((mark) => mark.type.name))
    const active = activeFormattingMarks(markNames)
    if (active.length === 0) {
      flush()
      return false
    }

    current.push({ from: pos, to: pos + node.nodeSize, active, isDelimiter: markNames.has('markdownDelimiter') })
    return false
  })
  flush()

  const leaves: Leaf[] = []
  for (const group of groups) {
    const lastIndex = new Map<FormattingMark, number>()
    group.forEach((raw, index) => {
      for (const mark of raw.active) lastIndex.set(mark, index)
    })

    const seen = new Set<FormattingMark>()
    group.forEach((raw, index) => {
      if (raw.isDelimiter) {
        const isBefore = raw.active.every((mark) => !seen.has(mark))
        const syntax = isBefore ? 'before' : 'after'
        leaves.push({
          from: raw.from,
          to: raw.to,
          kind: 'delimiter',
          class: delimiterClass(raw.active, syntax),
          syntax,
        })
        if (!isBefore) {
          for (const mark of raw.active) if (lastIndex.get(mark) === index) seen.delete(mark)
        }
      } else {
        leaves.push({
          from: raw.from,
          to: raw.to,
          kind: 'content',
          class: raw.active.map((mark) => CONTENT_CLASS[mark]).join(' '),
        })
        for (const mark of raw.active) seen.add(mark)
      }
    })
  }

  return leaves
}

/**
 * Each leaf becomes three same-range decorations. Per prosemirror-view's
 * `computeOuterDeco`/`patchOuterDeco`, same-range `nodeName`-bearing
 * decorations nest in the order they're pushed-later pushes wrap
 * earlier ones-so pushing `data-slate-string` first, `data-slate-leaf`
 * second, and `data-slate-node` third reliably produces
 * `data-slate-node > data-slate-leaf > data-slate-string > (text)`.
 *
 * `leaf.class` goes on the *string* span only-the innermost wrapper,
 * the one actually holding the text-not on `data-slate-leaf` or
 * `data-slate-node` above it. Those two are pure structure with no text of
 * their own directly inside them, so there's nothing there for a
 * conflicting rule to win against; `class` on them would just be dead
 * weight. The one span that *does* need it directly on itself is
 * `data-slate-string`: a global rule (`p, span { font-medium }` in
 * styles.css) matches every `<span>` in the app, including this one, and a
 * rule matching an element directly always overrides a value it would
 * otherwise have inherited from an ancestor, regardless of specificity --
 * so even if `data-slate-leaf` above it correctly computed `font-semibold`,
 * that value would never reach the text unless `data-slate-string` also
 * carries the class itself, outranking `font-medium` there specifically
 * (a class selector beats a bare-tag one).
 *
 * Each leaf gets its *own* `data-slate-node="text"` wrapper rather than one
 * wrapper shared across a whole contiguous run: ProseMirror decorations
 * decorate existing nodes, they can't introduce a new ancestor spanning
 * several sibling text nodes at once-a decoration whose range crosses
 * multiple children gets reapplied to each child individually rather than
 * producing one shared parent. Structurally slightly different from a
 * literal Slate DOM dump (which nests every leaf of a run under one
 * `data-slate-node`), but every leaf still carries the same attributes and
 * CSS hooks.
 */
function buildLeafDecorations(doc: ProseMirrorNode): DecorationSet {
  const decorations: Decoration[] = []
  for (const leaf of computeLeaves(doc)) {
    decorations.push(
      Decoration.inline(leaf.from, leaf.to, { nodeName: 'span', class: leaf.class, 'data-slate-string': 'true' }),
    )
    decorations.push(
      Decoration.inline(leaf.from, leaf.to, {
        nodeName: 'span',
        'data-slate-leaf': 'true',
        ...(leaf.syntax ? { 'data-markdown-syntax': leaf.syntax } : {}),
      }),
    )
    decorations.push(Decoration.inline(leaf.from, leaf.to, { nodeName: 'span', 'data-slate-node': 'text' }))
  }
  return DecorationSet.create(doc, decorations)
}

/**
 * Decorations are recomputed from a plugin *state* that only updates on
 * `tr.docChanged`, not read fresh on every `props.decorations` call --
 * ProseMirror invokes `decorations` on every state read, including
 * selection-only transactions (clicking to place the cursor, arrow-key
 * navigation). Rebuilding the entire decoration set-and therefore
 * forcing the view to rebuild every leaf/string/node span in the DOM --
 * on every one of those would be wasted work at best; at worst, doing it
 * exactly when a click is landing is the kind of DOM instability that
 * causes intermittent selection glitches right at click time. Reusing the
 * same `DecorationSet` object when the doc hasn't changed keeps the DOM
 * (and the click) stable.
 */
export const slateLeafDecorationsKey = new PluginKey<DecorationSet>('slateLeafDecorations')

export const SlateLeafDecorations = Extension.create({
  name: 'slateLeafDecorations',

  addProseMirrorPlugins() {
    const key = slateLeafDecorationsKey
    return [
      new Plugin({
        key,
        state: {
          init: (_, { doc }) => buildLeafDecorations(doc),
          apply: (tr, decorations) => (tr.docChanged ? buildLeafDecorations(tr.doc) : decorations),
        },
        props: { decorations: (state) => key.getState(state) },
      }),
    ]
  },
})
