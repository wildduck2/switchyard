import { flatLessons, lessonKey } from "@/content/keys"
import { type State, useProgress } from "@/progress/store"
import type { Course, Module } from "@switchyard/kit/types"

/**
 * How far into a course the learner has been let.
 *
 * Lessons open one at a time: the furthest one that can be opened is the first that is not
 * finished, and everything after it is shut. Anything already finished stays open, so earlier work
 * can be re-read at any point — the lock is on running ahead, not on going back.
 *
 * Returns the index into `flatLessons`, which is every ready lesson of the course in order. A
 * course with nothing done yet returns 0, its first lesson.
 */
/**
 * Keyed on the saved progress itself, which is replaced wholesale on every change rather than
 * edited, so a hit can never be stale. Without it the frontier — one number, the same for every row
 * on the page — was scanned out of the lesson list again for each of the 240 rows that asked.
 */
const frontierCache = new WeakMap<State, Map<string, number>>()

export function frontier(course: Course, s: State): number {
  let per = frontierCache.get(s)
  if (!per) {
    per = new Map()
    frontierCache.set(s, per)
  }
  const hit = per.get(course.id)
  if (hit !== undefined) return hit
  const flat = flatLessons(course)
  const next = flat.findIndex((f) => !s.lessons[f.key]?.completed)
  const at = next === -1 ? Math.max(0, flat.length - 1) : next
  per.set(course.id, at)
  return at
}

/** where a lesson falls in the course's order, or -1 if it is not in it */
const positions = new WeakMap<Course, Map<string, number>>()

function positionOf(course: Course, key: string): number {
  let m = positions.get(course)
  if (!m) {
    m = new Map(flatLessons(course).map((f) => [f.key, f.index]))
    positions.set(course, m)
  }
  return m.get(key) ?? -1
}

/** whether a lesson is still shut, by the rule above */
export function lessonLocked(course: Course, moduleId: string, lessonId: string, s: State): boolean {
  const key = lessonKey(course.id, moduleId, lessonId)
  const i = positionOf(course, key)
  // a lesson that is not ready is not part of the sequence, and is already shown as planned
  if (i === -1) return false
  // A lesson already finished stays open even when something before it is not. Progress saved
  // before lessons opened in order can hold any set of finished lessons, and taking one back from
  // someone who has done it would be the lock reaching backwards, which is not what it is for.
  if (s.lessons[key]?.completed) return false
  return i > frontier(course, s)
}

/**
 * Whether a module's exam is still shut.
 *
 * An exam asks about the whole module, so it opens when the module's ready lessons are all
 * finished — before that it could only be guessed at, which teaches nothing and spends an attempt.
 */
export function examLocked(course: Course, m: Module, s: State): boolean {
  return m.lessons.some((l) => l.ready && !s.lessons[lessonKey(course.id, m.id, l.id)]?.completed)
}

/** how many of a module's ready lessons are left before its exam opens */
export function lessonsLeftInModule(course: Course, m: Module, s: State): number {
  return m.lessons.filter((l) => l.ready && !s.lessons[lessonKey(course.id, m.id, l.id)]?.completed).length
}

/** the lesson to send someone to when they ask for one that is still shut */
export function nextOpenLesson(course: Course, s: State) {
  return flatLessons(course)[frontier(course, s)]
}

// the page components look a course up and may not find one, and a hook cannot be called only
// when they do, so these take the undefined and lock nothing in that case
export const useLessonLocked = (course: Course | undefined, moduleId: string, lessonId: string) =>
  useProgress((s) => (course ? lessonLocked(course, moduleId, lessonId, s) : false))

export const useExamLocked = (course: Course | undefined, m: Module | undefined) => useProgress((s) => (course && m ? examLocked(course, m, s) : false))

export const useLessonsLeft = (course: Course | undefined, m: Module | undefined) => useProgress((s) => (course && m ? lessonsLeftInModule(course, m, s) : 0))

export const useNextOpenLesson = (course: Course | undefined) => useProgress((s) => (course ? nextOpenLesson(course, s) : undefined))
