import type { Course, LessonRef } from "../types"
import { list, type Obj, str, yamlAt } from "./yaml"

/**
 * Course outline. `lessonInfo` tells which lesson files exist (and their minutes) so the
 * outline can mark planned lessons, and `exams` which modules have an exam file.
 */
export function compileCourse(src: string, file: string, lessonInfo: Map<string, { minutes: number }>, exams: Set<string>): Course {
  const o = yamlAt(src, file, 1)
  const sb = (o.sandbox ?? {}) as Obj
  const modules = list(o, "modules").map((m) => {
    const mo = m as Obj
    const mid = str(mo, "id", file, null)
    const lessons: LessonRef[] = list(mo, "lessons").map((l) => {
      const lo = l as Obj
      const id = str(lo, "id", file, null)
      const info = lessonInfo.get(`${mid}/${id}`)
      return { id, title: str(lo, "title", file, null), objective: str(lo, "objective", file, null, false), ready: !!info, minutes: info?.minutes }
    })
    return { id: mid, title: str(mo, "title", file, null), outcome: str(mo, "outcome", file, null, false), lessons, hasExam: exams.has(mid) }
  })
  return {
    id: str(o, "id", file, null),
    title: str(o, "title", file, null),
    tagline: str(o, "tagline", file, null, false),
    description: str(o, "description", file, null, false),
    level: str(o, "level", file, null, false),
    sandbox: { image: str(sb, "image", file, null, false), notes: str(sb, "notes", file, null, false) },
    modules,
  }
}
