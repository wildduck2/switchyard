import { lazy } from "react"

// every page but the catalog loads on first visit, so the landing page stays small
const load = {
  course: () => import("@/pages/course"),
  module: () => import("@/pages/module"),
  lesson: () => import("@/pages/lesson"),
  exam: () => import("@/pages/exam"),
  sandbox: () => import("@/pages/sandbox"),
  progress: () => import("@/pages/progress"),
  resources: () => import("@/pages/resources"),
  review: () => import("@/pages/review"),
}

export const CoursePage = lazy(() => load.course().then((m) => ({ default: m.CoursePage })))
export const ModulePage = lazy(() => load.module().then((m) => ({ default: m.ModulePage })))
export const LessonPage = lazy(() => load.lesson().then((m) => ({ default: m.LessonPage })))
export const ExamPage = lazy(() => load.exam().then((m) => ({ default: m.ExamPage })))
export const SandboxPage = lazy(() => load.sandbox().then((m) => ({ default: m.SandboxPage })))
export const ProgressPage = lazy(() => load.progress().then((m) => ({ default: m.ProgressPage })))
export const ReviewPage = lazy(() => load.review().then((m) => ({ default: m.ReviewPage })))
export const ResourcesPage = lazy(() => load.resources().then((m) => ({ default: m.ResourcesPage })))

/** fetch the rest once the first page is up, so moving around never waits on the network */
export function prefetchPages() {
  for (const l of Object.values(load)) l().catch(() => {})
}
