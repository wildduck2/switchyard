import { ArrowLeftIcon, LibraryBigIcon } from "lucide-react"

import { getCourse } from "@/content"
import { ModuleCard } from "./course"
import { NotFound } from "./not-found"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"

export function ModulePage({ courseId, moduleId }: { courseId: string; moduleId: string }) {
  const course = getCourse(courseId)
  const index = course?.modules.findIndex((m) => m.id === moduleId) ?? -1
  if (!course || index < 0) return <NotFound />
  const module = course.modules[index]
  const prev = course.modules[index - 1]
  const next = course.modules[index + 1]
  return (
    <div className={cn(PAGE, "flex flex-col gap-6 py-10")}>
      <a href={`#/learn/${course.id}`} className="inline-flex w-fit items-center gap-1.5 text-sm text-muted-foreground hover:text-foreground md:hidden">
        <ArrowLeftIcon className="size-3.5" />
        {course.title}
      </a>
      <ModuleCard course={course} module={module} index={index} heading="h1" />
      {module.lessons.some((l) => l.ready) && (
        <a
          href={`#/learn/${course.id}/resources?module=${module.id}`}
          className="inline-flex w-fit items-center gap-2 text-sm font-medium text-muted-foreground hover:text-foreground"
        >
          <LibraryBigIcon className="size-4" />
          Resources for this module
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
