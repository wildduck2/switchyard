/**
 * Where the learner was, kept in this browser so a reload goes back there: how far down the page
 * they had scrolled, and which question of an exam attempt they were on. One of each is kept, the
 * last; any other page opens at its top, any other attempt at its first question.
 */
import { type RefObject, useEffect, useRef } from "react"

import { browserStore, isRecord, readJson, type Store, writeJson } from "@/lib/stored"

const PLACE = "switchyard.place"
const QUESTION = "switchyard.exam.question"

export function savePlace(route: string, top: number, store: Store = browserStore): void {
  writeJson(PLACE, { route, top: Math.round(top) }, store)
}

/** how far down to scroll `route` as it loads, or null to leave it at its top */
export function placeFor(route: string, store: Store = browserStore): number | null {
  const v = readJson(PLACE, store)
  return isRecord(v) && v.route === route && typeof v.top === "number" && v.top > 0 ? v.top : null
}

export function saveQuestion(attempt: string, i: number, store: Store = browserStore): void {
  writeJson(QUESTION, { attempt, i }, store)
}

/** the question of `count` to show as the attempt loads */
export function questionFor(attempt: string, count: number, store: Store = browserStore): number {
  const v = readJson(QUESTION, store)
  if (!isRecord(v) || v.attempt !== attempt || !Number.isInteger(v.i) || (v.i as number) < 0) return 0
  return Math.min(v.i as number, Math.max(count - 1, 0))
}

/** what the learner does to scroll: any of them ends going back to the place kept */
const INPUTS = ["wheel", "touchstart", "keydown", "pointerdown"] as const

/**
 * Keeps the place `scroller` is scrolled to on `route`, and goes back to it as the page first
 * loads. The page grows as its parts load, so it tries again each time the page grows, until it
 * gets there, the learner scrolls, or a few seconds pass.
 */
export function useKeptPlace(scroller: RefObject<HTMLElement | null>, route: string) {
  const at = useRef(route)
  at.current = route

  useEffect(() => {
    const el = scroller.current
    if (!el) return
    let t: ReturnType<typeof setTimeout> | undefined
    const keep = () => {
      clearTimeout(t)
      t = setTimeout(() => savePlace(at.current, el.scrollTop), 200)
    }
    el.addEventListener("scroll", keep, { passive: true })
    return () => {
      clearTimeout(t)
      el.removeEventListener("scroll", keep)
    }
  }, [scroller])

  useEffect(() => {
    const el = scroller.current
    const top = placeFor(at.current)
    if (!el || top === null) return
    const go = () => {
      el.scrollTop = top
      if (Math.abs(el.scrollTop - top) < 2) stop()
    }
    const grows = new ResizeObserver(go)
    const stop = () => {
      grows.disconnect()
      clearTimeout(t)
      for (const e of INPUTS) el.removeEventListener(e, stop)
    }
    for (const c of el.children) grows.observe(c)
    for (const e of INPUTS) el.addEventListener(e, stop, { passive: true })
    const t = setTimeout(stop, 5000)
    go()
    return stop
  }, [scroller])
}
