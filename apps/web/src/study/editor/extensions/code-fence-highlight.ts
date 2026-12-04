import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import { common, createLowlight } from 'lowlight'
import { findFenceMatches, type Line } from './code-fence-integrity'

const lowlight = createLowlight(common)

// Same structural-typing workaround as renderer/plugins/code-block.tsx --
// `hast` ships no usable types under this project's module settings, so the
// tree shape is derived from `lowlight.highlight`'s own return type.
type Root = ReturnType<typeof lowlight.highlight>
type RootContent = Root['children'][number]

type Segment = { charFrom: number; charTo: number; docFrom: number; docTo: number }

/**
 * `lowlight.highlight(lang, text)` is run against `contentLines` joined by
 * `'\n'`-a plain string with no idea that some of those newlines are
 * real doc positions (`hardBreak` nodes) while the rest of each line is
 * ordinary text. `buildSegments` reconstructs that mapping: one segment per
 * line's text (its char range mirrors the joined string, its doc range is
 * the line's own real `from`/`to`) plus one 1-character segment per joining
 * `'\n'` (mapped onto the `hardBreak` node sitting at that exact doc
 * position, since a line's own `to`-see code-fence-integrity.ts's
 * `paragraphLines`-already points at the position right before it).
 */
function buildSegments(lines: Line[]): Segment[] {
  const segments: Segment[] = []
  let running = 0

  lines.forEach((line, i) => {
    segments.push({ charFrom: running, charTo: running + line.text.length, docFrom: line.from, docTo: line.to })
    running += line.text.length
    if (i !== lines.length - 1) {
      segments.push({ charFrom: running, charTo: running + 1, docFrom: line.to, docTo: line.to + 1 })
      running += 1
    }
  })

  return segments
}

/**
 * Maps one `[from, to)` char range from the joined-lines string back to doc
 * position ranges, splitting at line boundaries as needed-a single hljs
 * token can span a line break (an unterminated multi-line string/comment),
 * in which case it becomes one decoration per line rather than one
 * contiguous range a real `hardBreak` node sits in the middle of.
 */
function mapRangeToDocRanges(segments: Segment[], from: number, to: number): { from: number; to: number }[] {
  const ranges: { from: number; to: number }[] = []
  for (const segment of segments) {
    const start = Math.max(from, segment.charFrom)
    const end = Math.min(to, segment.charTo)
    if (start >= end) continue
    ranges.push({ from: segment.docFrom + (start - segment.charFrom), to: segment.docFrom + (end - segment.charFrom) })
  }
  return ranges
}

/**
 * Walks a `hast` tree (as returned by `lowlight.highlight`) collecting each
 * text leaf's `[from, to)` offset into the joined source string alongside
 * its accumulated `hljs-*` class names-an element's own class combines
 * with its ancestors' (rare in practice; most grammars emit one flat span
 * per token, but a few, e.g. `hljs-title.function_`, nest), joined the same
 * way `renderer/plugins/code-block.tsx`'s `hastToReact` joins a single
 * element's own `className` array.
 */
function collectTokenRanges(
  node: RootContent,
  cursor: { pos: number },
  classes: string[],
  out: { from: number; to: number; className: string }[],
): void {
  if (node.type === 'text') {
    const from = cursor.pos
    cursor.pos += node.value.length
    if (classes.length) out.push({ from, to: cursor.pos, className: classes.join(' ') })
    return
  }
  if (node.type === 'element') {
    const ownClasses = Array.isArray(node.properties?.className) ? (node.properties.className as string[]) : []
    for (const child of node.children)
      collectTokenRanges(child as RootContent, cursor, [...classes, ...ownClasses], out)
  }
}

/**
 * Builds the `hljs-*` token decorations for one fence's content-exported
 * so code-fence-provisional.ts can reuse the exact same highlighting logic
 * for a fence that's still being typed (opening fence present, no closing
 * one yet), not just a `findFenceMatches`-recognized complete one.
 */
export function highlightContentDecorations(lang: string, contentLines: Line[]): Decoration[] {
  if (!lang || !lowlight.registered(lang)) return []

  const joined = contentLines.map((line) => line.text).join('\n')
  if (!joined) return []

  const tree = lowlight.highlight(lang, joined)
  const tokens: { from: number; to: number; className: string }[] = []
  const cursor = { pos: 0 }
  for (const child of tree.children) collectTokenRanges(child as RootContent, cursor, [], tokens)

  const segments = buildSegments(contentLines)
  const decorations: Decoration[] = []
  for (const token of tokens) {
    for (const range of mapRangeToDocRanges(segments, token.from, token.to)) {
      decorations.push(Decoration.inline(range.from, range.to, { class: token.className }))
    }
  }
  return decorations
}

function buildHighlightDecorations(doc: ProseMirrorNode): DecorationSet {
  const decorations: Decoration[] = []

  doc.forEach((node, pos) => {
    if (node.type.name !== 'paragraph') return
    for (const fence of findFenceMatches(node, pos)) {
      decorations.push(...highlightContentDecorations(fence.lang, fence.contentLines))
    }
  })

  return DecorationSet.create(doc, decorations)
}

export const codeFenceHighlightKey = new PluginKey<DecorationSet>('codeFenceHighlight')

/**
 * Live syntax-highlight colors for a code fence's content, the composer-side
 * counterpart to `renderer/plugins/code-block.tsx`'s `lowlight`-via-`hast`
 * walk for sent messages-same library, same "common" language set, same
 * class-per-token output (`rich-text.css`'s `hljs-*` rules already color
 * both). Decoration-driven rather than baked into `CodeFenceMark`'s own
 * `renderHTML`: a mark's `renderHTML` builds a text run's DOM once, not on
 * every content change, so a plain-JS token walk there wouldn't re-color as
 * the code inside the fence keeps changing-decorations, recomputed fresh
 * on every doc-changing transaction, are the only way highlighting stays in
 * sync with what's actually typed.
 */
export const CodeFenceHighlight = Extension.create({
  name: 'codeFenceHighlight',

  addProseMirrorPlugins() {
    const key = codeFenceHighlightKey
    return [
      new Plugin({
        key,
        state: {
          init: (_, { doc }) => buildHighlightDecorations(doc),
          apply: (tr, decorations) => (tr.docChanged ? buildHighlightDecorations(tr.doc) : decorations),
        },
        props: { decorations: (state) => key.getState(state) },
      }),
    ]
  },
})
