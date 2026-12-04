import * as React from "react"

import type { Route } from "@/app/router"
import type { StudyContext } from "../context"
import { studyContext } from "../context"
import { isEmptyDoc } from "../notes/excerpt"
import { study, useStudy } from "../store"
import { StudyPopupView } from "./study-popup-view"

const NoteEditor = React.lazy(() => import("../editor/note-editor"))
const BookmarksPanel = React.lazy(() => import("../bookmarks/bookmarks-panel"))

const MARGIN = 16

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

/** The lesson's note, reloaded whenever the lesson changes (the key). An emptied note is deleted. */
function LessonNote({ lessonKey }: { lessonKey: string }) {
  const note = useStudy((s) => s.notes.byLesson[lessonKey] ?? null)
  return (
    <NoteEditor
      key={lessonKey}
      value={note?.json ?? null}
      onChange={(json, text) => (isEmptyDoc(json) ? study.deleteNote(lessonKey) : study.setNote(lessonKey, json, text))}
    />
  )
}

/** The single global note, shown on every non-lesson page. */
function GlobalNote() {
  const note = useStudy((s) => s.notes.global)
  return <NoteEditor key="global" value={note?.json ?? null} onChange={(json, text) => study.setGlobalNote(json, text)} />
}

function StudyBody({ context }: { context: StudyContext }) {
  if (context.mode === "lesson") return <LessonNote lessonKey={context.lessonKey} />
  return <GlobalNote />
}

/** a centered, muted line for a tab with nothing to show yet */
function TabPlaceholder({ children }: { children: React.ReactNode }) {
  return <div className="px-3 py-8 text-center text-muted-foreground text-sm">{children}</div>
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
  const tab = useStudy((s) => s.ui.lastTab) ?? "notes"
  const ref = React.useRef<HTMLDivElement>(null)
  const moved = React.useRef(false)

  // Keep the saved corner on screen: after mount, whenever the popup's own size changes (expanding
  // to the card, collapsing to the pill, the editor growing) via a ResizeObserver, and when the
  // window resizes. Measuring the live element, not the pill, is why opening a card near an edge no
  // longer overhangs.
  React.useEffect(() => {
    const el = ref.current
    if (!el || !pos) return
    const fit = () => {
      const clamped = clampCorner(pos, { w: el.offsetWidth, h: el.offsetHeight }, { w: window.innerWidth, h: window.innerHeight })
      if (clamped.right !== pos.right || clamped.bottom !== pos.bottom) study.setPos(clamped)
    }
    fit()
    const observer = new ResizeObserver(fit)
    observer.observe(el)
    window.addEventListener("resize", fit)
    return () => {
      observer.disconnect()
      window.removeEventListener("resize", fit)
    }
  }, [pos])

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

  const style: React.CSSProperties = pos ? { right: pos.right, bottom: pos.bottom } : { right: MARGIN, bottom: MARGIN }

  const body = (
    <React.Suspense fallback={<div className="px-3 py-6 text-center text-muted-foreground text-sm">Loading…</div>}>
      {tab === "highlights" ? (
        <TabPlaceholder>Select text in a lesson to highlight it.</TabPlaceholder>
      ) : tab === "bookmarks" ? (
        <BookmarksPanel context={context} />
      ) : (
        <StudyBody context={context} />
      )}
    </React.Suspense>
  )

  return (
    <div ref={ref} className="fixed z-50" style={style}>
      <StudyPopupView collapsed={collapsed} onToggle={onToggle} tab={tab} onTab={study.setTab} handleProps={{ onPointerDown: startDrag(!collapsed) }}>
        {collapsed ? null : body}
      </StudyPopupView>
    </div>
  )
}
