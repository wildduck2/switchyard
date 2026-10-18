import { ArrowRightIcon, LockIcon } from "lucide-react"

import { Button } from "@/ui/button"
import type { Course } from "@switchyard/kit/types"
import { useNextOpenLesson } from "@/progress/gating"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"

/**
 * What a learner sees when they ask for something the course has not opened yet.
 *
 * The sidebar does not link to a locked lesson, but a bookmark, a shared link or the back button
 * still arrives here, so the page has to hold its own. It says why rather than only that, and
 * carries the way onward, because a wall with no door reads as a fault in the app.
 */
export function Locked({ title, reason, course }: { title: string; reason: string; course?: Course }) {
  const next = useNextOpenLesson(course)
  return (
    <div className={cn(PAGE, "flex max-w-2xl flex-col items-start gap-4 py-16")}>
      <span className="flex size-10 items-center justify-center rounded-full bg-muted text-muted-foreground">
        <LockIcon className="size-5" />
      </span>
      <h1 className="text-2xl font-semibold tracking-tight">{title}</h1>
      <p className="text-base leading-7 text-muted-foreground">{reason}</p>
      {next && (
        <Button asChild>
          <a href={`#/learn/${next.course.id}/${next.module.id}/${next.lesson.id}`}>
            Go to {next.lesson.title}
            <ArrowRightIcon />
          </a>
        </Button>
      )}
    </div>
  )
}
