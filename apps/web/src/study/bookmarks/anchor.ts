/**
 * A bookmark points at the spot you were reading: the lesson route plus the id of the heading
 * nearest the top of the viewport. Headings in lesson prose carry ids (headingId in
 * blocks/markdown.tsx), so the id is stable across reloads and survives small edits above it.
 */

export interface HeadingPos {
  id: string
  text: string
  /** distance from the top of the viewport, as getBoundingClientRect().top */
  top: number
}

/** the current heading: the last one at or above the threshold line, or the first if none has reached it yet */
export function pickAnchor(headings: HeadingPos[], threshold = 120): { id: string; text: string } | null {
  if (headings.length === 0) return null
  let best = headings[0]
  for (const h of headings) {
    if (h.top <= threshold) best = h
    else break
  }
  return { id: best.id, text: best.text }
}

/** read the lesson's headings from the DOM and pick the current one; browser-only, a no-op server-side */
export function captureAnchor(threshold = 120): { anchorId: string | null; label: string | null } {
  if (typeof document === "undefined") return { anchorId: null, label: null }
  const nodes = Array.from(document.querySelectorAll<HTMLElement>(".prose-lesson :is(h2, h3, h4)[id]"))
  const headings = nodes.map((n) => ({ id: n.id, text: (n.textContent ?? "").trim(), top: n.getBoundingClientRect().top }))
  const picked = pickAnchor(headings, threshold)
  return picked ? { anchorId: picked.id, label: picked.text } : { anchorId: null, label: null }
}

/** scroll a heading into view, retrying briefly while the lesson's content loads in; browser-only */
export function scrollToAnchor(anchorId: string | null, tries = 30) {
  if (typeof document === "undefined" || !anchorId) return
  let left = tries
  const tick = () => {
    const el = document.getElementById(anchorId)
    if (el) {
      el.scrollIntoView({ behavior: "smooth", block: "start" })
      return
    }
    if (left-- > 0) setTimeout(tick, 60)
  }
  tick()
}
