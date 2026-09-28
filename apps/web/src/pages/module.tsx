import { ArrowLeftIcon, LibraryBigIcon } from "lucide-react"

import { getCourse } from "@/content"
import { ModuleCard } from "./course"
import { NotFound } from "./not-found"

export function ModulePage({ courseId, moduleId }: { courseId: string; moduleId: string }) {
  const course = getCourse(courseId)
  const index = course?.modules.findIndex((m) => m.id === moduleId) ?? -1
  if (!course || index < 0) return <NotFound />
  const module = course.modules[index]
  const prev = course.modules[index - 1]
  const next = course.modules[index + 1]
  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col gap-6 px-5 py-10 md:px-8">
      <a href={`#/learn/${course.id}`} className="inline-flex w-fit items-center gap-1.5 text-sm text-muted-foreground hover:text-foreground md:hidden">
        <ArrowLeftIcon className="size-3.5" />
        {course.title}
      </a>
      <ModuleCard course={course} module={module} index={index} heading="h1" />
      {module.lessons.some((l) => l.ready) && (
        <a
          href={`#/learn/${course.id}/resources?module=${module.id}`}
          className="flex items-center gap-3 rounded-xl border bg-card px-5 py-4 transition-colors hover:bg-accent/40"
        >
          <LibraryBigIcon className="size-5 text-muted-foreground" />
          <span className="flex flex-col">
            <span className="font-medium">Resources for this module</span>
            <span className="text-sm text-muted-foreground">The docs behind each lesson, plus guides, talks, labs and tools to go further.</span>
          </span>
        </a>
      )}
      <nav className="flex justify-between gap-3 text-sm">
        {prev ? (
          <a href={`#/learn/${course.id}/${prev.id}`} rel="prev" className="text-muted-foreground hover:text-foreground">
            ← Module {index}: {prev.title}
          </a>
        ) : (
          <span />
        )}
        {next && (
          <a href={`#/learn/${course.id}/${next.id}`} rel="next" className="text-end text-muted-foreground hover:text-foreground">
            Module {index + 2}: {next.title} →
          </a>
        )}
      </nav>
    </div>
  )
}
