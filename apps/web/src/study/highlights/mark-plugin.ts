/**
 * A rehype plugin that paints stored highlights onto a lesson's rendered prose by wrapping each
 * matched quote in a `<mark>`. It is a no-op when there are no anchors, so ordinary Markdown pays
 * nothing, and it never descends into `code`/`pre` -- highlights are for prose, and code is left
 * exactly as the syntax highlighter produced it. Matching is per text node: a highlight that spans
 * an inline element (a bold word, a code span) simply does not match and stays an orphan, which is
 * the intended behaviour -- orphans are listed in the panel, never guessed back onto the page.
 */
import { findMatch, type QuoteAnchor } from "./anchor"

export interface MarkAnchor extends QuoteAnchor {
  id: string
  color: string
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

const SKIP = new Set(["code", "pre"])

function splitText(value: string, anchors: MarkAnchor[]): HastNode[] {
  const hits: { start: number; end: number; id: string; color: string }[] = []
  for (const a of anchors) {
    const m = findMatch(value, a)
    if (m) hits.push({ ...m, id: a.id, color: a.color })
  }
  if (hits.length === 0) return [{ type: "text", value }]
  hits.sort((x, y) => x.start - y.start)

  const out: HastNode[] = []
  let pos = 0
  for (const h of hits) {
    if (h.start < pos) continue // overlaps an earlier mark; leave it to the first one
    if (h.start > pos) out.push({ type: "text", value: value.slice(pos, h.start) })
    out.push({
      type: "element",
      tagName: "mark",
      properties: { className: ["study-hl", `study-hl-${h.color}`], "data-hl": h.id },
      children: [{ type: "text", value: value.slice(h.start, h.end) }],
    })
    pos = h.end
  }
  if (pos < value.length) out.push({ type: "text", value: value.slice(pos) })
  return out
}

function walk(node: HastElement | Hast, anchors: MarkAnchor[]) {
  const out: HastNode[] = []
  for (const child of node.children) {
    if (child.type === "text") {
      out.push(...splitText(child.value, anchors))
    } else {
      if (!SKIP.has(child.tagName)) walk(child, anchors)
      out.push(child)
    }
  }
  node.children = out
}

export function rehypeHighlights(anchors: MarkAnchor[]) {
  return (tree: Hast) => {
    if (anchors.length === 0) return
    walk(tree, anchors)
  }
}
