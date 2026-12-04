/**
 * Human titles for the ids the study data is keyed by, read from the course tree (`@/content`).
 * Lists and cards show these instead of raw ids; each falls back to the id when the content is gone
 * (an orphaned note or bookmark still names something). Imports `@/content`, so only reach for this
 * from browser-loaded code (the lazy panels), never from the SSR-tested popup shell.
 */
import { getCourse } from "@/content"

export const courseTitle = (course: string): string => getCourse(course)?.title ?? course

export const moduleTitle = (course: string, module: string): string => getCourse(course)?.modules.find((m) => m.id === module)?.title ?? module

export const lessonTitle = (course: string, module: string, lesson: string): string =>
  getCourse(course)
    ?.modules.find((m) => m.id === module)
    ?.lessons.find((l) => l.id === lesson)?.title ?? lesson
