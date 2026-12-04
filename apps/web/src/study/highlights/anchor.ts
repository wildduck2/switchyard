/**
 * A text-quote anchor, the W3C model: a highlight is remembered as the quoted text plus a short
 * window of the characters on either side. Re-finding it is a plain string search over a block's
 * text; when the quote occurs more than once, the surrounding context picks the right one. Nothing
 * here touches the DOM, so it is pure and unit-tested. A quote that no longer occurs returns null --
 * the highlight is an orphan, listed but never painted onto the page.
 */

export interface QuoteAnchor {
  quote: string
  prefix: string
  suffix: string
}

const WINDOW = 32

/** Capture the selected range [start, end) of a block's text as a quote with context on each side. */
export function createAnchor(text: string, start: number, end: number, window = WINDOW): QuoteAnchor {
  return {
    quote: text.slice(start, end),
    prefix: text.slice(Math.max(0, start - window), start),
    suffix: text.slice(end, end + window),
  }
}

/** longest common suffix length of a and b */
function commonSuffix(a: string, b: string): number {
  let n = 0
  while (n < a.length && n < b.length && a[a.length - 1 - n] === b[b.length - 1 - n]) n++
  return n
}

/** longest common prefix length of a and b */
function commonPrefix(a: string, b: string): number {
  let n = 0
  while (n < a.length && n < b.length && a[n] === b[n]) n++
  return n
}

/**
 * Find the quote in a block's text and return its [start, end) range, or null if it does not occur
 * with matching context. The quote may repeat across the lesson's blocks, so a plain substring hit is
 * not enough: the stored context is a gate, not just a tiebreaker. The best occurrence must agree with
 * at least half of the stored prefix+suffix (the part next to the quote, which survives a small edit
 * further out); below that, the highlight orphans rather than landing on the wrong text. With no stored
 * context to judge by, only a single unambiguous occurrence is accepted.
 */
export function findMatch(text: string, anchor: QuoteAnchor): { start: number; end: number } | null {
  if (anchor.quote === "") return null
  const occurrences: number[] = []
  for (let i = text.indexOf(anchor.quote); i !== -1; i = text.indexOf(anchor.quote, i + 1)) occurrences.push(i)
  if (occurrences.length === 0) return null

  let best = occurrences[0]
  let bestScore = -1
  for (const i of occurrences) {
    const score = commonSuffix(anchor.prefix, text.slice(0, i)) + commonPrefix(anchor.suffix, text.slice(i + anchor.quote.length))
    if (score > bestScore) {
      bestScore = score
      best = i
    }
  }

  const stored = anchor.prefix.length + anchor.suffix.length
  if (stored === 0) {
    if (occurrences.length !== 1) return null
  } else if (bestScore * 2 < stored) {
    return null
  }
  return { start: best, end: best + anchor.quote.length }
}
