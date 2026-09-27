import { useEffect, useState } from "react"
import { courses, loadExam, loadLesson, loadResources } from "virtual:courses"

import { buildAliasMap } from "@switchyard/kit/aliases"
import type { Course, Exam, Gradable, Lesson, LessonRef, Module, ResourceIndex } from "@switchyard/kit/types"
import type { Known } from "@/app/router"

export { courses }

export const getCourse = (id: string): Course | undefined => courses.find((c) => c.id === id)

/** old module and lesson ids, for redirects and saved progress */
export const aliasMap = buildAliasMap(courses)

export const known: Known = {
  module: (c, m) => !!getCourse(c)?.modules.some((x) => x.id === m),
  lesson: (c, m, l) =>
    !!getCourse(c)
      ?.modules.find((x) => x.id === m)
      ?.lessons.some((x) => x.id === l),
}

export const lessonKey = (course: string, module: string, lesson: string) => `${course}/${module}/${lesson}`
export const examKey = (course: string, module: string) => `${course}/${module}`

export interface FlatLesson {
  course: Course
  module: Module
  lesson: LessonRef
  key: string
  index: number
}

/** every ready lesson of a course in order */
export function flatLessons(course: Course): FlatLesson[] {
  const out: FlatLesson[] = []
  for (const m of course.modules)
    for (const l of m.lessons) if (l.ready) out.push({ course, module: m, lesson: l, key: lessonKey(course.id, m.id, l.id), index: out.length })
  return out
}

export const moduleNumber = (course: Course, moduleId: string) => course.modules.findIndex((m) => m.id === moduleId) + 1

export interface PartGroup {
  /** undefined for modules that name no part */
  part?: string
  modules: { module: Module; index: number }[]
}

/** modules grouped under their `part`, parts in order of first appearance */
export function modulesByPart(course: Course): PartGroup[] {
  const groups = new Map<string | undefined, PartGroup>()
  course.modules.forEach((module, index) => {
    let g = groups.get(module.part)
    if (!g) {
      g = { part: module.part, modules: [] }
      groups.set(module.part, g)
    }
    g.modules.push({ module, index })
  })
  return [...groups.values()]
}

export const isGradable = (b: { kind: string }): b is Gradable =>
  b.kind === "quiz" || b.kind === "command" || b.kind === "task" || b.kind === "exercise" || b.kind === "checklist"

/* ---------- async loading with a small cache ---------- */

const lessonCache = new Map<string, Lesson>()
const examCache = new Map<string, Exam>()

type Load<T> = { status: "loading" } | { status: "ready"; data: T } | { status: "missing" } | { status: "error"; error: string }

function useLoad<T>(key: string, cache: Map<string, T>, load: (k: string) => Promise<T | null>): Load<T> {
  const [state, setState] = useState<Load<T>>(() => {
    const hit = cache.get(key)
    return hit === undefined ? { status: "loading" } : { status: "ready", data: hit }
  })
  useEffect(() => {
    const hit = cache.get(key)
    if (hit !== undefined) {
      setState({ status: "ready", data: hit })
      return
    }
    let alive = true
    setState({ status: "loading" })
    load(key).then(
      (d) => {
        if (!alive) return
        if (!d) return setState({ status: "missing" })
        cache.set(key, d)
        setState({ status: "ready", data: d })
      },
      (e: Error) => alive && setState({ status: "error", error: e.message }),
    )
    return () => {
      alive = false
    }
  }, [key, cache, load])
  return state
}

const resourceCache = new Map<string, ResourceIndex>()

export const useLesson = (key: string) => useLoad(key, lessonCache, loadLesson)
export const useResources = (course: string) => useLoad(course, resourceCache, loadResources)
export const useExam = (key: string) => useLoad(key, examCache, loadExam)

async function cached<T>(key: string, cache: Map<string, T>, load: (k: string) => Promise<T | null>) {
  const hit = cache.get(key)
  if (hit !== undefined) return hit
  const v = await load(key)
  if (v) cache.set(key, v)
  return v
}

/** a lesson or exam outside React, through the same cache the pages use */
export const fetchLesson = (key: string) => cached(key, lessonCache, loadLesson)
export const fetchExam = (key: string) => cached(key, examCache, loadExam)

/** gradable item ids per lesson, needed for progress without loading every lesson */
export async function lessonItemIds(key: string) {
  const l = await fetchLesson(key)
  return l ? l.blocks.filter(isGradable).map((b) => b.id) : []
}
