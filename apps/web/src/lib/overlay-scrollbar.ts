import { type PointerEvent as ReactPointerEvent, type RefObject, useCallback, useEffect, useRef, useState } from "react"

/** what a scroll box reports about itself: where it is, how tall its content is, how tall its view is */
export interface ScrollMetrics {
  scrollTop: number
  scrollHeight: number
  clientHeight: number
}

/** the thumb is never shorter than this, so a long list still has one to see and grab */
const MIN_THUMB = 24
/** how long the thumb stays after the last scroll */
const HIDE_MS = 900

/**
 * Where a scrollbar's thumb sits, in pixels down its track, and how tall it is.
 *
 * Null when there is nothing to scroll; a pixel of slack covers a box whose height rounds up.
 * The offset is clamped, because a list bounced past either end reports a scroll the track has
 * no room for.
 */
export function thumbGeometry({ scrollTop, scrollHeight, clientHeight }: ScrollMetrics): { size: number; offset: number } | null {
  const range = scrollHeight - clientHeight
  if (range <= 1 || clientHeight <= 0) return null
  const size = Math.max(MIN_THUMB, Math.round((clientHeight / scrollHeight) * clientHeight))
  const at = Math.min(Math.max(scrollTop, 0), range) / range
  return { size, offset: Math.round(at * (clientHeight - size)) }
}

/** how far to scroll the content when the thumb is dragged `delta` pixels along its track */
export function scrollForThumb(delta: number, { scrollHeight, clientHeight }: Omit<ScrollMetrics, "scrollTop">): number {
  const geometry = thumbGeometry({ scrollTop: 0, scrollHeight, clientHeight })
  if (!geometry) return 0
  return delta * ((scrollHeight - clientHeight) / (clientHeight - geometry.size))
}

/**
 * A scrollbar drawn over a scroll box, shown while it scrolls and hidden once it stops.
 *
 * The box hides its own bar (`no-scrollbar`), so nothing takes room at its edge and nothing
 * shifts when its content grows past its height. It scrolls as before, by wheel, touch and keys;
 * the thumb can also be dragged while it shows. It is measured only while it shows, which is
 * only while the box scrolls.
 */
export function useOverlayScrollbar(ref: RefObject<HTMLElement | null>) {
  const [metrics, setMetrics] = useState<ScrollMetrics | null>(null)
  const [shown, setShown] = useState(false)
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const held = useRef(false)
  const drag = useRef<{ y: number; top: number } | null>(null)

  const hideLater = useCallback(() => {
    clearTimeout(timer.current)
    timer.current = setTimeout(() => {
      if (!held.current) setShown(false)
    }, HIDE_MS)
  }, [])

  useEffect(() => {
    const el = ref.current
    if (!el) return
    const onScroll = () => {
      setMetrics({ scrollTop: el.scrollTop, scrollHeight: el.scrollHeight, clientHeight: el.clientHeight })
      setShown(true)
      hideLater()
    }
    el.addEventListener("scroll", onScroll, { passive: true })
    return () => {
      el.removeEventListener("scroll", onScroll)
      clearTimeout(timer.current)
    }
  }, [ref, hideLater])

  const geometry = metrics ? thumbGeometry(metrics) : null

  const thumb = {
    shown: shown && geometry !== null,
    size: geometry?.size ?? 0,
    offset: geometry?.offset ?? 0,
    onPointerEnter: () => {
      held.current = true
      clearTimeout(timer.current)
    },
    onPointerLeave: () => {
      held.current = drag.current !== null
      if (!held.current) hideLater()
    },
    onPointerDown: (e: ReactPointerEvent<HTMLElement>) => {
      const el = ref.current
      if (!el || e.button !== 0) return
      e.preventDefault()
      e.currentTarget.setPointerCapture(e.pointerId)
      drag.current = { y: e.clientY, top: el.scrollTop }
      held.current = true
    },
    onPointerMove: (e: ReactPointerEvent<HTMLElement>) => {
      const el = ref.current
      if (!el || !drag.current) return
      el.scrollTop = drag.current.top + scrollForThumb(e.clientY - drag.current.y, el)
    },
    onPointerUp: (e: ReactPointerEvent<HTMLElement>) => {
      drag.current = null
      held.current = false
      if (e.currentTarget.hasPointerCapture(e.pointerId)) e.currentTarget.releasePointerCapture(e.pointerId)
      hideLater()
    },
  }
  return thumb
}
