import type { RefObject } from "react"
import * as React from "react"

import { createAnchor, type QuoteAnchor } from "./anchor"
import { study } from "../store"

/** the four highlighter colours, shown as swatches; the value is stored and drives the mark class */
const COLORS: { color: string; label: string; swatch: string }[] = [
  { color: "yellow", label: "Yellow", swatch: "bg-yellow-300" },
  { color: "green", label: "Green", swatch: "bg-green-300" },
  { color: "blue", label: "Blue", swatch: "bg-blue-300" },
  { color: "pink", label: "Pink", swatch: "bg-pink-300" },
]

interface Pending {
  anchor: QuoteAnchor
  left: number
  top: number
}

/**
 * Read the current selection and, if it is a single run of text inside this lesson's prose (and not
 * inside a code block), return the text-quote anchor to store and where to float the toolbar.
 * Restricting to one text node is what lets the stored quote be found and painted back later -- a
 * selection that crosses a bold word or a code span is declined rather than saved as an orphan.
 */
function readSelection(container: HTMLElement): Pending | null {
  const sel = window.getSelection()
  if (!sel || sel.isCollapsed || sel.rangeCount === 0) return null
  const range = sel.getRangeAt(0)
  const node = range.startContainer
  if (node.nodeType !== Node.TEXT_NODE || range.endContainer !== node) return null
  const el = node.parentElement
  if (!el || !container.contains(el) || !el.closest(".prose-lesson") || el.closest("code, pre")) return null

  const text = node.textContent ?? ""
  const start = Math.min(range.startOffset, range.endOffset)
  const end = Math.max(range.startOffset, range.endOffset)
  if (end - start < 1) return null

  const rect = range.getBoundingClientRect()
  return { anchor: createAnchor(text, start, end), left: rect.left + rect.width / 2, top: rect.top }
}

/**
 * The highlighter that floats over a fresh text selection in the lesson. Pick a colour and the
 * quote is saved to the study store, which repaints the prose with the mark. Mounted once per
 * lesson page, scoped to the article it is given.
 */
export function SelectionToolbar({ container, lessonKey }: { container: RefObject<HTMLElement | null>; lessonKey: string }) {
  const [pending, setPending] = React.useState<Pending | null>(null)

  React.useEffect(() => {
    const host = container.current
    if (!host) return
    const sync = () => setPending(readSelection(host))
    const hide = () => setPending(null)
    const clear = () => {
      if (window.getSelection()?.isCollapsed) setPending(null)
    }
    host.addEventListener("mouseup", sync)
    document.addEventListener("selectionchange", clear)
    window.addEventListener("scroll", hide, true)
    return () => {
      host.removeEventListener("mouseup", sync)
      document.removeEventListener("selectionchange", clear)
      window.removeEventListener("scroll", hide, true)
    }
  }, [container])

  if (!pending) return null

  const add = (color: string) => {
    study.addHighlight(lessonKey, { ...pending.anchor, color })
    window.getSelection()?.removeAllRanges()
    setPending(null)
  }

  // above the selection, centered on it, clamped to the viewport
  const left = Math.min(Math.max(pending.left, 92), window.innerWidth - 92)
  const top = Math.max(pending.top - 48, 8)

  return (
    <div
      className="-translate-x-1/2 fixed z-50 flex items-center gap-1 rounded-full border border-border bg-popover px-2 py-1.5 shadow-md"
      style={{ left, top }}
    >
      {COLORS.map((c) => (
        <button
          key={c.color}
          type="button"
          aria-label={`Highlight ${c.label}`}
          // preventDefault on press keeps the text selection from collapsing before the click lands
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => add(c.color)}
          className={`size-5 rounded-full ring-1 ring-black/10 transition-transform hover:scale-110 dark:ring-white/20 ${c.swatch}`}
        />
      ))}
    </div>
  )
}
