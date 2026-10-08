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
 * const scroll = useScrollable<HTMLPreElement>("Code")
 * return <pre {...scroll} className="overflow-x-auto">…</pre>
 * ```
 */
export function useScrollable<T extends HTMLElement>(label: string) {
  const ref = useRef<T>(null)
  const [scrollable, setScrollable] = useState(false)
  useEffect(() => {
    const el = ref.current
    if (!el || typeof ResizeObserver === "undefined") return
    // a scrollbar of its own takes a fraction of a pixel, so compare with a little room
    const measure = () => setScrollable(el.scrollWidth - el.clientWidth > 1 || el.scrollHeight - el.clientHeight > 1)
    measure()
    const ro = new ResizeObserver(measure)
    ro.observe(el)
    for (const child of Array.from(el.children)) ro.observe(child)
    // A box with a fixed maximum height never changes size, and text growing inside it is not a
    // size change of any element, so neither of those reaches a ResizeObserver. A streaming log is
    // exactly that shape, and it is the case this hook exists for, so watch the content too.
    const mo = new MutationObserver(measure)
    mo.observe(el, { childList: true, subtree: true, characterData: true })
    return () => {
      ro.disconnect()
      mo.disconnect()
    }
  }, [])
  return scrollable
    ? ({ ref, tabIndex: 0, role: "region", "aria-label": label } as const)
    : ({ ref, tabIndex: undefined, role: undefined, "aria-label": undefined } as const)
}
