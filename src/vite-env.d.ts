/// <reference types="vite/client" />

declare module "virtual:courses" {
  import type { Course, Exam, Lesson } from "@/learn/engine/types"
  export const courses: Course[]
  /** key: "<course>/<module>/<lesson>" */
  export function loadLesson(key: string): Promise<Lesson | null>
  /** key: "<course>/<module>" */
  export function loadExam(key: string): Promise<Exam | null>
}
