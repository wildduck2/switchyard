import * as React from "react"

import type { Route } from "@/app/router"
import { studyContext } from "../context"
import { study, useStudy } from "../store"
import { StudyPopupView } from "./study-popup-view"

const NotesPanel = React.lazy(() => import("../notes/notes-panel"))
const BookmarksPanel = React.lazy(() => import("../bookmarks/bookmarks-panel"))
const HighlightsPanel = React.lazy(() => import("../highlights/highlights-panel"))

const MARGIN = 16

/** the card's smallest useful size, and the square it opens at before the reader resizes it */
export const MIN_SIZE = { w: 300, h: 240 }
export const DEFAULT_SIZE = { w: 384, h: 384 }

/**
 * Keep the popup on screen by its bottom-right corner, leaving a margin. The position is the
 * distance from the viewport's right and bottom edges to the popup's, so the pill and the larger
 * card share the corner you grab and opening never makes it jump. A popup bigger than the viewport
 * pins to the bottom-right margin.
 */
export function clampCorner(
  pos: { right: number; bottom: number },
  size: { w: number; h: number },
  viewport: { w: number; h: number },
  margin = MARGIN,
): { right: number; bottom: number } {
  const maxRight = Math.max(margin, viewport.w - size.w - margin)
  const maxBottom = Math.max(margin, viewport.h - size.h - margin)
  return {
    right: Math.min(Math.max(pos.right, margin), maxRight),
    bottom: Math.min(Math.max(pos.bottom, margin), maxBottom),
  }
}

/** keep the card between its minimum and what the viewport can hold inside the margins */
export function clampSize(size: { w: number; h: number }, viewport: { w: number; h: number }, margin = MARGIN): { w: number; h: number } {
  return {
    w: Math.min(Math.max(size.w, MIN_SIZE.w), Math.max(MIN_SIZE.w, viewport.w - 2 * margin)),
    h: Math.min(Math.max(size.h, MIN_SIZE.h), Math.max(MIN_SIZE.h, viewport.h - 2 * margin)),
  }
}

/**
 * The floating study popup, mounted once for the whole app. It reads the route to decide which
 * note to show, persists its collapsed state and dragged position, and loads the editor lazily
 * so TipTap is only fetched when the popup is open.
 */
export function StudyPopup({ route }: { route: Route }) {
  const context = studyContext(route)
  const collapsed = useStudy((s) => s.ui.collapsed)
  const pos = useStudy((s) => s.ui.pos)
  const size = useStudy((s) => s.ui.size) ?? DEFAULT_SIZE
  const tab = useStudy((s) => s.ui.lastTab) ?? "notes"
  const ref = React.useRef<HTMLDivElement>(null)
  const moved = React.useRef(false)

  // Keep the saved corner on screen: after mount, whenever the popup's own size changes (expanding
  // to the card, collapsing to the pill, the editor growing) via a ResizeObserver, and when the
  // window resizes. Measuring the live element, not the pill, is why opening a card near an edge no
  // longer overhangs.
  React.useEffect(() => {
    const el = ref.current
    if (!el) return
    const fit = () => {
      const view = { w: window.innerWidth, h: window.innerHeight }
      // A viewport too small for the saved size shrinks the card. This runs even before a first drag
      // (pos still null), so an oversized card can never strand its header and resize grip off-screen.
      if (!collapsed) {
        const fitted = clampSize(size, view)
        if (fitted.w !== size.w || fitted.h !== size.h) study.setSize(fitted)
      }
      // The corner is re-clamped only once the card has a dragged-to position.
      if (pos) {
        const clamped = clampCorner(pos, { w: el.offsetWidth, h: el.offsetHeight }, view)
        if (clamped.right !== pos.right || clamped.bottom !== pos.bottom) study.setPos(clamped)
      }
    }
    fit()
    const observer = new ResizeObserver(fit)
    observer.observe(el)
    window.addEventListener("resize", fit)
    return () => {
      observer.disconnect()
      window.removeEventListener("resize", fit)
    }
  }, [pos, size, collapsed])

  // Drag from the pill (collapsed) or the header (expanded). On the header a press on the collapse
  // button is left alone; on the pill the whole thing is the handle, and a plain tap still opens it.
  // The pointer offset is measured from the bottom-right corner so the anchored corner tracks the cursor.
  const startDrag = (skipButtons: boolean) => (event: React.PointerEvent) => {
    const el = ref.current
    if (!el || event.button !== 0) return
    if (skipButtons && (event.target as HTMLElement).closest("button")) return
    moved.current = false
    const rect = el.getBoundingClientRect()
    const grabX = rect.right - event.clientX
    const grabY = rect.bottom - event.clientY
    const startX = event.clientX
    const startY = event.clientY

    const onMove = (e: PointerEvent) => {
      if (!moved.current && Math.abs(e.clientX - startX) + Math.abs(e.clientY - startY) < 4) return
      moved.current = true
      const next = clampCorner(
        { right: window.innerWidth - (e.clientX + grabX), bottom: window.innerHeight - (e.clientY + grabY) },
        { w: el.offsetWidth, h: el.offsetHeight },
        { w: window.innerWidth, h: window.innerHeight },
      )
      el.style.right = `${next.right}px`
      el.style.bottom = `${next.bottom}px`
      el.style.left = "auto"
      el.style.top = "auto"
    }
    const onUp = () => {
      window.removeEventListener("pointermove", onMove)
      window.removeEventListener("pointerup", onUp)
      if (!moved.current) return // a tap, not a drag: leave the click to open or collapse
      const r = el.getBoundingClientRect()
      study.setPos({ right: window.innerWidth - r.right, bottom: window.innerHeight - r.bottom })
    }
    window.addEventListener("pointermove", onMove)
    window.addEventListener("pointerup", onUp)
  }

  // the click that ends a drag must not also toggle collapsed
  const onToggle = () => {
    if (moved.current) {
      moved.current = false
      return
    }
    study.setCollapsed(!collapsed)
  }

  // Resize from the top-left grip: the bottom-right corner is anchored to the viewport, so the card
  // grows up and to the left as the grip is dragged. stopPropagation keeps it from starting a move.
  const startResize = (event: React.PointerEvent) => {
    const el = ref.current
    if (!el || event.button !== 0) return
    event.preventDefault()
    event.stopPropagation()
    const rect = el.getBoundingClientRect()
    const right = rect.right
    const bottom = rect.bottom
    const onMove = (e: PointerEvent) => {
      const next = clampSize({ w: right - e.clientX, h: bottom - e.clientY }, { w: window.innerWidth, h: window.innerHeight })
      el.style.width = `${next.w}px`
      el.style.height = `${next.h}px`
    }
    const onUp = () => {
      window.removeEventListener("pointermove", onMove)
      window.removeEventListener("pointerup", onUp)
      study.setSize({ w: el.offsetWidth, h: el.offsetHeight })
    }
    window.addEventListener("pointermove", onMove)
    window.addEventListener("pointerup", onUp)
  }

  // the card's size lives on the positioning element; the pill sizes itself to its content
  const style: React.CSSProperties = {
    ...(pos ? { right: pos.right, bottom: pos.bottom } : { right: MARGIN, bottom: MARGIN }),
    ...(collapsed ? {} : { width: size.w, height: size.h }),
  }

  const body = (
    <React.Suspense fallback={<div className="px-3 py-6 text-center text-muted-foreground text-sm">Loading…</div>}>
      {tab === "highlights" ? (
        <HighlightsPanel context={context} />
      ) : tab === "bookmarks" ? (
        <BookmarksPanel context={context} />
      ) : (
        <NotesPanel context={context} />
      )}
    </React.Suspense>
  )

  return (
    <div ref={ref} className="fixed z-50" style={style}>
      <StudyPopupView
        collapsed={collapsed}
        onToggle={onToggle}
        tab={tab}
        onTab={study.setTab}
        handleProps={{ onPointerDown: startDrag(!collapsed) }}
        onResizeStart={startResize}
      >
        {collapsed ? null : body}
      </StudyPopupView>
    </div>
  )
}
