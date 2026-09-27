/// <reference types="vite/client" />

declare module "virtual:courses" {
  import type { Course, Exam, Lesson, ResourceIndex } from "@switchyard/kit/types"
  export const courses: Course[]
  /** key: "<course>/<module>/<lesson>" */
  export function loadLesson(key: string): Promise<Lesson | null>
  /** key: "<course>/<module>" */
  export function loadExam(key: string): Promise<Exam | null>
  /** every source and resource of a course, in its own chunk */
  export function loadResources(course: string): Promise<ResourceIndex | null>
}
