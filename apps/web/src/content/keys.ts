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

/** every ready lesson of a course in order */
export function flatLessons(course: Course): FlatLesson[] {
  const out: FlatLesson[] = []
  for (const m of course.modules)
    for (const l of m.lessons) if (l.ready) out.push({ course, module: m, lesson: l, key: lessonKey(course.id, m.id, l.id), index: out.length })
  return out
}
