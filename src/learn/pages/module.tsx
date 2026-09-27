import { ArrowLeftIcon } from "lucide-react"

import { getCourse } from "../content"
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
      <a href={`#/learn/${course.id}`} className="inline-flex w-fit items-center gap-1.5 text-sm text-muted-foreground hover:text-foreground">
        <ArrowLeftIcon className="size-3.5" />
        {course.title}
      </a>
      <ModuleCard course={course} module={module} index={index} />
      <nav className="flex justify-between gap-3 text-sm">
        {prev ? (
          <a href={`#/learn/${course.id}/${prev.id}`} className="text-muted-foreground hover:text-foreground">
            ← Module {index}: {prev.title}
          </a>
        ) : (
          <span />
        )}
        {next && (
          <a href={`#/learn/${course.id}/${next.id}`} className="text-end text-muted-foreground hover:text-foreground">
            Module {index + 2}: {next.title} →
          </a>
        )}
      </nav>
    </div>
  )
}
