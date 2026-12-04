import * as React from "react"

import type { Route } from "@/app/router"
import type { StudyContext } from "../context"
import { studyContext } from "../context"
import { isEmptyDoc } from "../notes/excerpt"
import { study, useStudy } from "../store"
import { StudyPopupView } from "./study-popup-view"

const NoteEditor = React.lazy(() => import("../editor/note-editor"))

const MARGIN = 16

/** Keep a top-left position within the viewport, leaving a margin. A popup bigger than the viewport pins to the top-left. */
export function clampToViewport(
  pos: { x: number; y: number },
  size: { w: number; h: number },
  viewport: { w: number; h: number },
  margin = MARGIN,
): { x: number; y: number } {
  const maxX = Math.max(margin, viewport.w - size.w - margin)
  const maxY = Math.max(margin, viewport.h - size.h - margin)
  return {
    x: Math.min(Math.max(pos.x, margin), maxX),
    y: Math.min(Math.max(pos.y, margin), maxY),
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

/**
 * The floating study popup, mounted once for the whole app. It reads the route to decide which
 * note to show, persists its collapsed state and dragged position, and loads the editor lazily
 * so TipTap is only fetched when the popup is open.
 */
export function StudyPopup({ route }: { route: Route }) {
  const context = studyContext(route)
  const collapsed = useStudy((s) => s.ui.collapsed)
  const pos = useStudy((s) => s.ui.pos)
  const ref = React.useRef<HTMLDivElement>(null)
  const dragOffset = React.useRef<{ dx: number; dy: number } | null>(null)

  // after mount, and whenever the saved position changes, pull it back onto the current viewport
  React.useEffect(() => {
    const el = ref.current
    if (!el || !pos) return
    const clamped = clampToViewport(pos, { w: el.offsetWidth, h: el.offsetHeight }, { w: window.innerWidth, h: window.innerHeight })
    if (clamped.x !== pos.x || clamped.y !== pos.y) study.setPos(clamped)
  }, [pos])

  const onHandlePointerDown = (event: React.PointerEvent) => {
    const el = ref.current
    if (!el || event.button !== 0) return
    if ((event.target as HTMLElement).closest("button")) return // let the collapse control take its own click
    const rect = el.getBoundingClientRect()
    dragOffset.current = { dx: event.clientX - rect.left, dy: event.clientY - rect.top }

    const onMove = (e: PointerEvent) => {
      const off = dragOffset.current
      if (!off) return
      const next = clampToViewport(
        { x: e.clientX - off.dx, y: e.clientY - off.dy },
        { w: el.offsetWidth, h: el.offsetHeight },
        { w: window.innerWidth, h: window.innerHeight },
      )
      el.style.left = `${next.x}px`
      el.style.top = `${next.y}px`
      el.style.right = "auto"
      el.style.bottom = "auto"
    }
    const onUp = () => {
      window.removeEventListener("pointermove", onMove)
      window.removeEventListener("pointerup", onUp)
      dragOffset.current = null
      const r = el.getBoundingClientRect()
      study.setPos({ x: r.left, y: r.top })
    }
    window.addEventListener("pointermove", onMove)
    window.addEventListener("pointerup", onUp)
  }

  const style: React.CSSProperties = pos ? { left: pos.x, top: pos.y } : { right: MARGIN, bottom: MARGIN }

  return (
    <div ref={ref} className="fixed z-50" style={style}>
      <StudyPopupView
        context={context}
        collapsed={collapsed}
        onToggle={() => study.setCollapsed(!collapsed)}
        handleProps={collapsed ? undefined : { onPointerDown: onHandlePointerDown }}
      >
        {collapsed ? null : (
          <React.Suspense fallback={<div className="px-3 py-6 text-center text-muted-foreground text-sm">Loading editor…</div>}>
            <StudyBody context={context} />
          </React.Suspense>
        )}
      </StudyPopupView>
    </div>
  )
}
