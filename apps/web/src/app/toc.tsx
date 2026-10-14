import { ArrowDownIcon, ArrowUpIcon, BookOpenTextIcon } from "lucide-react"
import { type RefObject, useCallback, useEffect, useMemo, useRef, useState } from "react"

import { activeHeading, type TocRow, tocPadding, tocPath } from "@/lib/toc"
import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Separator } from "@/ui/separator"

/** a heading of the page, as the list shows it: 1 for a section, 2 for a subsection */
interface Entry {
  el: HTMLElement
  title: string
  depth: number
}

/** a heading this near the top of the view is the one being read */
const THRESHOLD = 100
/** this near the end, the page counts as scrolled to the bottom */
const AT_BOTTOM = 50
/** a clicked heading lands this far below the top of the view */
const OFFSET = 24
/** the longest a click holds its entry active while the page scrolls to it */
const LOCK_MS = 2000

/** the element that scrolls `el` up and down: the page here, inside the app's shell rather than the window */
function scrollParent(el: HTMLElement | null): HTMLElement | null {
  for (let p = el?.parentElement; p; p = p.parentElement) {
    const o = getComputedStyle(p).overflowY
    if (o === "auto" || o === "scroll") return p
  }
  return null
}

const behavior = (): ScrollBehavior => (window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth")

/** the page's h2 and h3 headings, read again whenever what is under `root` changes */
function useHeadings(root: RefObject<HTMLElement | null>) {
  const [entries, setEntries] = useState<Entry[]>([])
  useEffect(() => {
    const el = root.current
    if (!el) return
    let frame = 0
    const read = () => {
      cancelAnimationFrame(frame)
      frame = requestAnimationFrame(() => {
        const next = [...el.querySelectorAll<HTMLElement>("h2[id], h3[id]")].map((h) => ({
          el: h,
          title: h.textContent?.trim() ?? "",
          depth: h.tagName === "H2" ? 1 : 2,
        }))
        setEntries((prev) => (prev.length === next.length && prev.every((p, i) => p.el === next[i].el && p.title === next[i].title) ? prev : next))
      })
    }
    read()
    const watch = new MutationObserver(read)
    watch.observe(el, { childList: true, subtree: true, characterData: true })
    return () => {
      watch.disconnect()
      cancelAnimationFrame(frame)
    }
  }, [root])
  return entries
}

/**
 * Which entry the reader is in, followed as the page scrolls. A click sets it at once and holds it
 * while the page scrolls to the heading, so the entries the scroll passes do not flash by.
 */
function useActive(entries: Entry[], scroller: HTMLElement | null, self: RefObject<HTMLElement | null>) {
  const [active, setActive] = useState(-1)
  const held = useRef<number | null>(null)

  useEffect(() => {
    if (!scroller || !entries.length) return
    let pending = false
    const update = () => {
      if (pending) return
      pending = true
      requestAnimationFrame(() => {
        pending = false
        // hidden beside a narrow page, the list is not read: measure nothing until it shows again
        if (held.current !== null || !self.current?.getClientRects().length) return
        const top = scroller.getBoundingClientRect().top
        const i = activeHeading(
          entries.map((e) => e.el.getBoundingClientRect().top - top),
          { threshold: THRESHOLD, atBottom: scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - AT_BOTTOM, view: scroller.clientHeight },
        )
        // above the first heading the entry last read stays marked, as duck-ui does
        if (i >= 0) setActive(i)
      })
    }
    update()
    scroller.addEventListener("scroll", update, { passive: true })
    // the list's size changes as it is shown or hidden, which is when it has to catch up
    const shown = new ResizeObserver(update)
    if (self.current) shown.observe(self.current)
    return () => {
      scroller.removeEventListener("scroll", update)
      shown.disconnect()
    }
  }, [entries, scroller, self])

  const pick = useCallback(
    (i: number) => {
      const e = entries[i]
      if (!e || !scroller) return
      setActive(i)
      held.current = i
      // scrollend does not fire when the page is already there, hence the timer too
      const release = () => {
        if (held.current === i) held.current = null
      }
      scroller.addEventListener("scrollend", release, { once: true })
      setTimeout(release, LOCK_MS)
      const top = scroller.scrollTop + e.el.getBoundingClientRect().top - scroller.getBoundingClientRect().top - OFFSET
      scroller.scrollTo({ top, behavior: behavior() })
    },
    [entries, scroller],
  )
  return [active, pick] as const
}

/**
 * The entries with duck-ui's line down their side: one path through all of them, stepping in for
 * subsections, and the active entry's stretch of it drawn in the primary colour, sliding between
 * entries as the reader moves.
 */
function TocTree({ entries, active, onPick }: { entries: Entry[]; active: number; onPick: (i: number) => void }) {
  const box = useRef<HTMLDivElement>(null)
  const [rows, setRows] = useState<TocRow[]>([])

  useEffect(() => {
    const c = box.current
    if (!c) return
    const measure = () => {
      const next = [...c.querySelectorAll<HTMLElement>("[data-toc-entry]")].map((a, i) => {
        const s = getComputedStyle(a)
        return {
          top: a.offsetTop + parseFloat(s.paddingTop),
          bottom: a.offsetTop + a.clientHeight - parseFloat(s.paddingBottom),
          depth: entries[i]?.depth ?? 1,
        }
      })
      // a resize that moved no entry keeps the rows it had, and so the path, unrendered
      setRows((prev) =>
        prev.length === next.length && prev.every((p, i) => p.top === next[i].top && p.bottom === next[i].bottom && p.depth === next[i].depth) ? prev : next,
      )
    }
    const resize = new ResizeObserver(measure)
    resize.observe(c)
    measure()
    return () => resize.disconnect()
  }, [entries])

  // a long list scrolls on its own: keep the active entry in it
  useEffect(() => {
    const c = box.current
    const el = c?.querySelectorAll<HTMLElement>("[data-toc-entry]")[active]
    const list = c?.parentElement
    if (!el || !list) return
    const l = list.getBoundingClientRect()
    const r = el.getBoundingClientRect()
    if (r.top < l.top || r.bottom > l.bottom) list.scrollTo({ top: el.offsetTop - list.clientHeight / 2 + el.clientHeight / 2, behavior: behavior() })
  }, [active])

  const svg = useMemo(() => tocPath(rows), [rows])
  const thumb = rows[active] ? [rows[active].top, rows[active].bottom - rows[active].top] : [0, 0]

  return (
    <div ref={box} className="relative">
      {svg && (
        <svg
          aria-hidden="true"
          className="pointer-events-none absolute start-0 top-0"
          width={svg.width}
          height={svg.height}
          viewBox={`0 0 ${svg.width} ${svg.height}`}
        >
          <path d={svg.d} fill="none" stroke="currentColor" strokeLinecap="round" strokeLinejoin="round" strokeWidth={1} className="text-muted-foreground/20" />
        </svg>
      )}
      {entries.map((e, i) => (
        <button
          // the page's headings can repeat a title, so an entry is known by its place
          key={i}
          type="button"
          data-toc-entry
          aria-current={i === active ? "location" : undefined}
          onClick={() => onPick(i)}
          className={cn(
            "relative block w-full cursor-pointer py-1.5 text-start transition-colors wrap-break-word focus-visible:rounded-sm focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none",
            i === active ? "font-medium text-primary" : "text-muted-foreground hover:text-foreground",
          )}
          style={{ paddingInlineStart: tocPadding(e.depth) }}
        >
          {e.title}
        </button>
      ))}
      {svg && (
        <div
          aria-hidden="true"
          className="pointer-events-none absolute start-0 top-0"
          style={{
            width: svg.width,
            height: svg.height,
            maskImage: `url("data:image/svg+xml,${encodeURIComponent(
              `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${svg.width} ${svg.height}"><path d="${svg.d}" stroke="black" stroke-width="2" fill="none" /></svg>`,
            )}")`,
          }}
        >
          <div className="bg-primary transition-all duration-300 ease-out" style={{ marginTop: thumb[0], height: thumb[1] }} />
        </div>
      )}
    </div>
  )
}

/**
 * duck-ui's "On this page" (@gentleduck/docs docs-toc): the headings under `root`, the one being
 * read marked, a click scrolling to it, and the page actions under them. It stays in view beside
 * the page as it scrolls, as tall as the page's view and no taller, so its own list scrolls when
 * the page has more headings than fit.
 */
export function TableOfContents({ root }: { root: RefObject<HTMLElement | null> }) {
  const entries = useHeadings(root)
  const self = useRef<HTMLDivElement>(null)
  const [scroller, setScroller] = useState<HTMLElement | null>(null)
  const [height, setHeight] = useState<number>()
  const [active, pick] = useActive(entries, scroller, self)

  useEffect(() => {
    const s = scrollParent(root.current)
    setScroller(s)
    if (!s) return
    const resize = new ResizeObserver(() => setHeight(s.clientHeight))
    resize.observe(s)
    return () => resize.disconnect()
  }, [root])

  if (!entries.length) return null
  const to = (top: number) => scroller?.scrollTo({ top, behavior: behavior() })

  return (
    <div ref={self} className="sticky top-0 -mt-10 flex flex-col py-10" style={{ maxHeight: height }}>
      <div className="flex min-h-0 flex-1 flex-col gap-2">
        <div className="flex shrink-0 items-center gap-2">
          <BookOpenTextIcon aria-hidden="true" className="size-4" />
          <p className="font-medium">On This Page</p>
        </div>
        <div className="no-scrollbar min-h-0 flex-1 overflow-y-auto">
          <TocTree entries={entries} active={active} onPick={pick} />
        </div>
      </div>
      <Separator className="my-4 shrink-0" />
      <nav aria-label="Page actions" className="flex shrink-0 flex-col gap-1">
        <Button variant="link" size="sm" className="justify-start" onClick={() => to(0)}>
          <ArrowUpIcon aria-hidden="true" className="size-3.5" />
          Scroll to top
        </Button>
        <Button variant="link" size="sm" className="justify-start" onClick={() => to(scroller?.scrollHeight ?? 0)}>
          <ArrowDownIcon aria-hidden="true" className="size-3.5" />
          Scroll to bottom
        </Button>
      </nav>
    </div>
  )
}
