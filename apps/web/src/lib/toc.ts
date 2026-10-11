/**
 * The arithmetic behind a page's "On this page" list, after duck-ui's (@gentleduck/docs docs-toc).
 * Kept apart from the DOM: the caller measures, these decide.
 */

/** an entry of the list as drawn: where its text starts and ends, and 1 for a section or 2 for a subsection */
export interface TocRow {
  top: number
  bottom: number
  depth: number
}

/** how far right of the list's edge the line runs beside an entry */
export const tocLineOffset = (depth: number) => (depth >= 2 ? 12 : 0)

/** how far an entry's text is indented, clear of the line */
export const tocPadding = (depth: number) => (depth >= 2 ? 28 : 16)

/**
 * The heading the reader is in, by the headings' tops measured from the top of the page's view.
 *
 * It is the last heading scrolled up to `threshold`. At the end of the page the last heading in
 * view wins instead, since a short last section may never scroll that far. -1 while every heading
 * is still below the threshold.
 */
export function activeHeading(tops: number[], { threshold, atBottom, view }: { threshold: number; atBottom: boolean; view: number }) {
  if (atBottom) {
    for (let i = tops.length - 1; i >= 0; i--) if (tops[i] < view) return i
  }
  let best = -1
  tops.forEach((top, i) => {
    if (top <= threshold) best = i
  })
  return best
}

/**
 * One SVG path down the entries, stepping right beside a subsection's: a single stroke, so the
 * corners where the depth changes draw without seams.
 */
export function tocPath(rows: TocRow[]): { d: string; width: number; height: number } | null {
  if (!rows.length) return null
  const d: string[] = []
  let width = 0
  let height = 0
  let prev: { offset: number; bottom: number } | null = null
  for (const r of rows) {
    const offset = tocLineOffset(r.depth) + 1
    width = Math.max(width, offset)
    height = Math.max(height, r.bottom)
    if (!prev) d.push(`M${offset} ${r.top}`)
    else if (r.top !== prev.bottom || offset !== prev.offset) d.push(`L${offset} ${r.top}`)
    d.push(`L${offset} ${r.bottom}`)
    prev = { offset, bottom: r.bottom }
  }
  return { d: d.join(" "), width: width + 1, height }
}
