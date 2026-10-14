/**
 * Lookup for code that was coloured at build time.
 *
 * The HTML arrives on the lesson record, so there is nothing to load and nothing to wait
 * for: a block is already coloured on first paint. This replaced a browser-side
 * highlighter that pulled in 11 grammars and two themes, then recoloured every block on
 * every view.
 */
import { createContext, useContext } from "react"

/** `{ key: pre-html }` for the lesson on screen, from `highlightsOf` in the Vite plugin. */
export type Highlights = Record<string, string>

export const HighlightsContext = createContext<Highlights | null>(null)

/**
 * Stable key for a fence.
 *
 * FNV-1a over `lang\0code`. Must stay identical to `highlightKey` in `vite/highlight.ts`,
 * which cannot be imported here: it loads the native compiler. Eight lines duplicated is
 * the cheaper half of that trade.
 */
export function highlightKey(lang: string, code: string): string {
  let h = 0x811c9dc5
  const s = `${lang}\u0000${code}`
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return (h >>> 0).toString(36)
}

/**
 * The highlighted `<pre>` for a block, or null to render it as plain text.
 *
 * Null is normal rather than a failure: a console transcript is rendered as cards and
 * never highlighted, and a lesson opened in dev before the plugin has recompiled it has
 * no map yet. Plain, correctly-spaced code is the fallback in both cases.
 */
export function useHighlighted(code: string, lang: string): string | null {
  const map = useContext(HighlightsContext)
  if (!map) return null
  return map[highlightKey(lang, code)] ?? null
}
