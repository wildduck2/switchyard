import { useEffect, useRef, useState } from "react"

/**
 * Props for a box that scrolls its own content, so a keyboard can reach it.
 *
 * A box that scrolls and holds nothing focusable is unreachable: Tab passes over it, and whatever
 * sits past the visible edge cannot be read at all. That is most of this course's code blocks,
 * where the long command is exactly the part that overflows.
 *
 * Giving every such box a permanent tab stop would trade one problem for another, though — most of
 * them fit, and each would be a stop that does nothing. So the stop exists only while the content
 * really does overflow, measured on the element and on its content, since either can change size
 * without the other. Spread the result onto the scrolling element:
 *
 * ```tsx
 * const scroll = useScrollable<HTMLPreElement>("Code", code)
 * return <pre {...scroll} className="overflow-x-auto">{code}</pre>
 * ```
 */
/** the four numbers that decide whether a box has content outside itself */
export type Extent = { scrollWidth: number; clientWidth: number; scrollHeight: number; clientHeight: number }

/**
 * Whether a box's content reaches past the box, in either direction.
 *
 * The slack matters: a sub-pixel device ratio, a border rounded to a fraction or a scrollbar
 * measured a hair wide all leave a difference of less than a pixel on a box that fits perfectly,
 * and treating that as overflow would hand a tab stop to every table on the page.
 */
export function overflows(m: Extent) {
  return m.scrollWidth - m.clientWidth > 1 || m.scrollHeight - m.clientHeight > 1
}

/**
 * @param content whatever decides what is inside the box — the code string, the output lines, the
 *   log text. Measuring again when it changes is the whole of keeping up with it: every box here
 *   is filled by React from props, so content arriving (a check's output, a log line) or being
 *   replaced (a lesson's code block reused at the same position in the next lesson, since blocks
 *   are keyed by index) is a render, and a render is where this belongs. A box whose own size
 *   changes is the ResizeObserver's job, and that is all it is needed for.
 */
/** so that the first run measures even when the content being watched is itself undefined */
const UNMEASURED = Symbol("unmeasured")

export function useScrollable<T extends HTMLElement>(label: string, content?: unknown) {
  const ref = useRef<T>(null)
  const [scrollable, setScrollable] = useState(false)
  const measured = useRef<unknown>(UNMEASURED)

  // the box's own size, for as long as it is mounted: this is what a window resize changes
  useEffect(() => {
    const el = ref.current
    if (!el || typeof ResizeObserver === "undefined") return
    const ro = new ResizeObserver(() => setScrollable(overflows(el)))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  // and what is in it, measured after the render that changed it, since the numbers come from the
  // DOM and are only right once React has put the new content there
  useEffect(() => {
    if (measured.current === content) return
    measured.current = content
    const el = ref.current
    if (el) setScrollable(overflows(el))
  })

  return scrollable
    ? ({ ref, tabIndex: 0, role: "region", "aria-label": label } as const)
    : ({ ref, tabIndex: undefined, role: undefined, "aria-label": undefined } as const)
}
