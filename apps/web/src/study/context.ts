/**
 * What the study popup should show for the current route.
 *   lesson   -> that lesson's note (lessonKey is the store key)
 *   scope    -> a course page or a module/exam page: the note belongs to the course, module named when we have one
 *   overview -> a page outside any course: the module-group cards (later slice)
 */
import type { Route } from "@/app/router"

export type StudyContext =
  | { mode: "lesson"; course: string; module: string; lesson: string; lessonKey: string }
  | { mode: "scope"; course: string; module?: string }
  | { mode: "overview" }

export function studyContext(route: Route): StudyContext {
  switch (route.page) {
    case "lesson":
      return { mode: "lesson", course: route.course, module: route.module, lesson: route.lesson, lessonKey: `${route.course}/${route.module}/${route.lesson}` }
    case "module":
    case "exam":
      return { mode: "scope", course: route.course, module: route.module }
    case "course":
    case "resources":
      return { mode: "scope", course: route.course }
    default:
      return { mode: "overview" }
  }
}
