import type { Course, LessonRef, Module } from "@switchyard/kit/types"

export const lessonKey = (course: string, module: string, lesson: string) => `${course}/${module}/${lesson}`
export const examKey = (course: string, module: string) => `${course}/${module}`

export interface FlatLesson {
  course: Course
  module: Module
  lesson: LessonRef
  key: string
  index: number
}

/**
 * Built once per course and kept.
 *
 * A course is static data from the build, so this list cannot go stale, and it is asked for far
 * more often than it looks. Deciding whether one lesson is locked needs the whole ordering, and the
 * course outline asks that of all 240 rows while it draws them — rebuilding a 240-entry list for
 * each of them, several times over, was a few hundred thousand objects per render.
 */
const flatCache = new WeakMap<Course, FlatLesson[]>()

/** every ready lesson of a course in order */
export function flatLessons(course: Course): FlatLesson[] {
  const hit = flatCache.get(course)
  if (hit) return hit
  const out: FlatLesson[] = []
  for (const m of course.modules)
    for (const l of m.lessons) if (l.ready) out.push({ course, module: m, lesson: l, key: lessonKey(course.id, m.id, l.id), index: out.length })
  flatCache.set(course, out)
  return out
}
