/**
 * A rehype plugin that paints stored highlights onto a lesson's rendered prose by wrapping each
 * matched quote in a `<mark>`. It is a no-op when there are no anchors, so ordinary Markdown pays
 * nothing.
 *
 * A highlight is matched against a whole block's text (a paragraph, list item, heading, cell...),
 * not one text node, so a selection that runs across a bold word, a link or an em is painted across
 * all of them -- each inline piece gets its own `<mark>` carrying the same id. Code is never painted:
 * an inline `code` span contributes nothing to the block's text, so a highlight simply spans around
 * it, and a fenced `pre` block is left exactly as the syntax highlighter produced it. A quote that no
 * longer occurs in its block matches nothing and stays an orphan, listed in the panel, never guessed
 * back onto the page. The matcher that joins block text here must mirror the DOM reader in
 * selection-capture (highlight-layer) so a saved quote is always re-findable.
 */
import { findMatch, type QuoteAnchor } from "./anchor"
import { buildRuns, type Run, type TreeAdapter } from "./block-runs"

export interface MarkAnchor extends QuoteAnchor {
  id: string
  color: string
  /** the highlight carries a comment; drives an indicator class on the mark */
  noted?: boolean
}

export interface HastText {
  type: "text"
  value: string
}
export interface HastElement {
  type: "element"
  tagName: string
  properties?: Record<string, unknown>
  children: HastNode[]
}
// lesson prose, rendered with react-markdown and no raw-HTML pass, is elements and text only
export type HastNode = HastText | HastElement
export interface Hast {
  type: "root"
  children: HastNode[]
}

/** never painted inside: inline `code` and fenced `pre` both keep their own rendering */
export const SKIP = new Set(["code", "pre"])
/**
 * Elements a highlight may span without ending its block run. Everything not listed (and not in
 * SKIP) is treated as a block boundary -- a new run on each side -- and recursed into on its own.
 */
export const INLINE = new Set([
  "a",
  "abbr",
  "b",
  "bdi",
  "bdo",
  "br",
  "cite",
  "code",
  "data",
  "del",
  "em",
  "i",
  "ins",
  "kbd",
  "mark",
  "q",
  "s",
  "samp",
  "small",
  "span",
  "strong",
  "sub",
  "sup",
  "time",
  "u",
  "var",
  "wbr",
])

interface Hit {
  start: number
  end: number
  id: string
  color: string
  noted?: boolean
}

// lesson prose is HAST elements and text; the run builder treats text, elements and the root uniformly
const hast: TreeAdapter<HastElement | Hast, HastText> = {
  isText: (n): n is HastText => (n as HastNode).type === "text",
  value: (t) => t.value,
  tagName: (n) => ("tagName" in n ? n.tagName : ""),
  children: (n) => n.children,
}

function markNode(hit: Hit, value: string): HastElement {
  const className = ["study-hl", `study-hl-${hit.color}`]
  if (hit.noted) className.push("study-hl-noted")
  return { type: "element", tagName: "mark", properties: { className, "data-hl": hit.id }, children: [{ type: "text", value }] }
}

/** split one text node against the run's hits, returning the node unchanged when no hit touches it */
function paintNode(node: HastText, base: number, hits: Hit[]): HastNode[] {
  const out: HastNode[] = []
  const len = node.value.length
  let pos = 0
  for (const h of hits) {
    const s = h.start - base
    const e = Math.min(len, h.end - base)
    if (e <= pos || s >= len) continue
    const from = Math.max(s, pos)
    if (from > pos) out.push({ type: "text", value: node.value.slice(pos, from) })
    out.push(markNode(h, node.value.slice(from, e)))
    pos = e
  }
  if (out.length === 0) return [node]
  if (pos < len) out.push({ type: "text", value: node.value.slice(pos) })
  return out
}

function wrapRun(run: Run<HastElement | Hast, HastText>, anchors: MarkAnchor[]) {
  const hits: Hit[] = []
  for (const a of anchors) {
    const m = findMatch(run.text, a)
    if (m) hits.push({ start: m.start, end: m.end, id: a.id, color: a.color, noted: a.noted })
  }
  if (hits.length === 0) return
  hits.sort((x, y) => x.start - y.start)
  const kept: Hit[] = []
  let end = -1
  for (const h of hits) {
    if (h.start < end) continue // overlaps an earlier mark; leave it to the first one
    kept.push(h)
    end = h.end
  }
  // rebuild each owner's children once, replacing just its segment text nodes with their painted split
  const byOwner = new Map<HastElement | Hast, Map<HastText, HastNode[]>>()
  for (const s of run.segs) {
    let m = byOwner.get(s.owner)
    if (!m) {
      m = new Map()
      byOwner.set(s.owner, m)
    }
    m.set(s.node, paintNode(s.node, s.start, kept))
  }
  for (const [owner, replace] of byOwner) {
    owner.children = owner.children.flatMap((c) => (c.type === "text" && replace.has(c) ? (replace.get(c) as HastNode[]) : [c]))
  }
}

export function rehypeHighlights(anchors: MarkAnchor[]) {
  return (tree: Hast) => {
    if (anchors.length === 0) return
    for (const run of buildRuns(tree, hast, INLINE, SKIP)) wrapRun(run, anchors)
  }
}
