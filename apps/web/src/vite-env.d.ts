/// <reference types="vite/client" />

declare module "virtual:courses" {
  import type { ComponentType } from "react"
  import type { Course, Exam, Lesson, ResourceIndex } from "@switchyard/kit/types"
  /** published courses (drafts too in dev), by order then title */
  export const courses: Course[]
  /** the sandbox profiles in sandboxes/, with their add-ons */
  export const profiles: { name: string; title: string; description: string; maxNodes: number; addons: { name: string; title: string }[] }[]
  /** key: "<course>/<module>/<lesson>" */
  export function loadLesson(key: string): Promise<Lesson | null>
  /** key: "<course>/<module>" */
  export function loadExam(key: string): Promise<Exam | null>
  /** every source and resource of a course, in its own chunk */
  export function loadResources(course: string): Promise<ResourceIndex | null>
  /** a course's diagram components by name, in its own chunk */
  export function loadDiagrams(course: string): Promise<Record<string, ComponentType<{ caption?: string }>>>
}
