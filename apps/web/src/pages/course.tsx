import { ArrowRightIcon, BoxIcon, CheckCircle2Icon, FileCheck2Icon, LibraryBigIcon, LockIcon } from "lucide-react"

import { CourseIcon } from "@/blocks/course-icon"
import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { getCourse, lessonKey, modulesByPart } from "@/content"
import type { Course, Module } from "@switchyard/kit/types"
import { InlineMarkdown, Markdown } from "@/blocks/markdown"
import { lessonCount, ProgressBar, ProgressRing, StatusIcon, useCourseProgress, useLessonStatus, useModuleProgress } from "@/blocks/status"
import { useLessonLocked, useLessonsLeft } from "@/progress/gating"
import { useContinue } from "./catalog"
import { NotFound } from "./not-found"

function LessonRow({ course, module, lesson, n }: { course: Course; module: Module; lesson: Module["lessons"][number]; n: number }) {
  const status = useLessonStatus(lessonKey(course.id, module.id, lesson.id), lesson.ready)
  const locked = useLessonLocked(course, module.id, lesson.id)
  const body = (
    <>
      {locked && lesson.ready ? <LockIcon className="mt-0.5 size-4 shrink-0 text-muted-foreground/60" /> : <StatusIcon status={status} className="mt-0.5" />}
      <span className="min-w-0 flex-1">
        <span className={cn("block text-sm font-medium", !lesson.ready && "text-muted-foreground")}>
          <span className="me-1.5 text-muted-foreground tabular-nums">{n}.</span>
          {lesson.title}
        </span>
        {lesson.objective && <InlineMarkdown className="mt-0.5 block text-xs leading-5 text-muted-foreground">{lesson.objective}</InlineMarkdown>}
      </span>
      {lesson.ready ? (
        <span className="shrink-0 text-xs text-muted-foreground tabular-nums">{lesson.minutes} min</span>
      ) : (
        <Badge variant="outline" size="sm" className="shrink-0 text-muted-foreground">
          soon
        </Badge>
      )}
    </>
  )
  return lesson.ready && !locked ? (
    <a href={`#/learn/${course.id}/${module.id}/${lesson.id}`} className="flex items-start gap-3 rounded-lg px-3 py-2.5 transition-colors hover:bg-accent/60">
      {body}
    </a>
  ) : (
    <div className="flex items-start gap-3 px-3 py-2.5" title={locked && lesson.ready ? "Finish the lesson before this one to open it" : undefined}>
      {body}
    </div>
  )
}

/** the module exam, which opens once the module's own lessons are done */
function ExamRow({ course, module, passed, score }: { course: Course; module: Module; passed: boolean; score: number | null }) {
  const left = useLessonsLeft(course, module)
  const body = (
    <>
      {left > 0 ? (
        <LockIcon className="size-4 text-muted-foreground/60" />
      ) : (
        <FileCheck2Icon className={cn("size-4", passed ? "text-success" : "text-muted-foreground")} />
      )}
      <span className="flex-1">Module exam</span>
      <span className="text-xs text-muted-foreground">
        {left > 0 ? `${left} ${left === 1 ? "lesson" : "lessons"} left` : score !== null ? `best ${Math.round(score)}%` : "theory and practical"}
      </span>
    </>
  )
  return left > 0 ? (
    <div className="flex items-center gap-3 px-3 py-2.5 text-sm font-medium text-muted-foreground">{body}</div>
  ) : (
    <a
      href={`#/learn/${course.id}/${module.id}/exam`}
      className="flex items-center gap-3 rounded-lg px-3 py-2.5 text-sm font-medium transition-colors hover:bg-accent/60"
    >
      {body}
    </a>
  )
}

export function ModuleCard({
  course,
  module,
  index,
  open,
  heading: Heading = "h3",
}: {
  course: Course
  module: Module
  index: number
  open?: boolean
  /** h1 on the module's own page, h3 under the course's part headings */
  heading?: "h1" | "h3"
}) {
  const p = useModuleProgress(course, module)
  const planned = p.ready === 0
  return (
    <section className={cn("overflow-hidden rounded-xl border bg-card", planned && "bg-card/60")}>
      <a href={`#/learn/${course.id}/${module.id}`} className="flex items-start gap-4 border-b px-5 py-4 transition-colors hover:bg-accent/40">
        <span
          className={cn(
            "flex size-9 shrink-0 items-center justify-center rounded-lg text-sm font-semibold tabular-nums",
            planned ? "bg-muted text-muted-foreground" : "bg-primary text-primary-foreground",
          )}
        >
          {index + 1}
        </span>
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2">
            <Heading className="font-semibold">{module.title}</Heading>
            {planned && (
              <Badge variant="outline" size="sm" className="text-muted-foreground">
                in the works
              </Badge>
            )}
            {p.examPassed && (
              <Badge variant="outline" size="sm" className="gap-1 border-success/30 bg-success/10 text-success">
                <FileCheck2Icon className="size-3" />
                Exam passed
              </Badge>
            )}
          </div>
          <p className="mt-1 text-sm leading-6 text-muted-foreground">{module.outcome}</p>
        </div>
        {!planned && (
          <ProgressRing value={p.done / p.ready} size={40}>
            {p.done}/{p.ready}
          </ProgressRing>
        )}
      </a>
      {open !== false && (
        <div className="flex flex-col p-2">
          {module.lessons.map((l, i) => (
            <LessonRow key={l.id} course={course} module={module} lesson={l} n={i + 1} />
          ))}
          {module.hasExam && <ExamRow course={course} module={module} passed={p.examPassed} score={p.examScore} />}
        </div>
      )}
    </section>
  )
}

export function CoursePage({ courseId }: { courseId: string }) {
  const course = getCourse(courseId)
  return course ? <CourseView course={course} /> : <NotFound />
}

function CourseView({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const next = useContinue(course)
  // asked of the counts rather than of the missing next lesson, which a course still being written
  // also has
  const complete = p.ready > 0 && p.done >= p.ready
  const minutes = course.modules.flatMap((m) => m.lessons).reduce((a, l) => a + (l.minutes ?? 0), 0)
  const firstPlanned = course.modules.findIndex((m) => !m.lessons.some((l) => l.ready))

  return (
    <div className="mx-auto flex w-full max-w-4xl flex-col gap-8 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-4">
        <p className="text-sm text-muted-foreground">
          {[course.level, `${course.modules.length} modules`, lessonCount(p.ready, p.total), `~${Math.max(1, Math.round(minutes / 60))} h`].join(" · ")}
        </p>
        <h1 className="flex items-center gap-3 text-3xl font-semibold tracking-tight text-balance">
          <span className="flex size-10 shrink-0 items-center justify-center rounded-xl bg-primary text-primary-foreground">
            <CourseIcon icon={course.icon} className="size-5.5" />
          </span>
          {course.title}
        </h1>
        <p className="max-w-3xl text-base leading-7 text-muted-foreground">{course.description}</p>
        <div className="flex max-w-md flex-col gap-1.5">
          <ProgressBar value={p.ready ? p.done / p.ready : 0} label={`${course.title} progress`} />
          <p className="text-xs text-muted-foreground tabular-nums">{p.done ? `${p.done} of ${p.ready} lessons done` : "Not started yet"}</p>
        </div>
        {/* Said once, here, so the locks further down the outline are a rule the reader already
            knows rather than something they work out by clicking one — and not said at all once
            everything is done, since by then it describes nothing on the page. */}
        {!complete && (
          <p className="flex items-start gap-2 text-sm text-muted-foreground">
            <LockIcon className="mt-0.5 size-3.5 shrink-0" />
            <span>Lessons open one at a time, each building on the one before it. A module's exam opens once its lessons are done.</span>
          </p>
        )}
        <div className="flex flex-wrap items-center gap-2">
          {next ? (
            <Button asChild>
              <a href={next.href}>
                {next.started ? "Continue" : p.done ? "Next lesson" : "Start with lesson 1"}
                <ArrowRightIcon />
              </a>
            </Button>
          ) : (
            complete && (
              <span className="flex items-center gap-1.5 text-sm font-medium text-success">
                <CheckCircle2Icon className="size-4" />
                Every lesson done
              </span>
            )
          )}
          <Button variant="ghost" asChild>
            <a href={`#/learn/${course.id}/resources`}>
              <LibraryBigIcon />
              Resources
            </a>
          </Button>
        </div>
      </header>

      {course.sandboxNotes && (
        <section className="flex items-start gap-3 rounded-xl border border-dashed p-4 text-sm">
          <BoxIcon className="mt-1 size-4 shrink-0 text-muted-foreground" />
          <Markdown className="min-w-0 text-sm text-muted-foreground">{course.sandboxNotes}</Markdown>
        </section>
      )}

      {modulesByPart(course).map((g) => (
        <section key={g.part ?? ""} className="flex flex-col gap-4">
          {g.part && <h2 className="text-sm font-semibold tracking-wide text-muted-foreground uppercase">{g.part}</h2>}
          {g.modules.map(({ module, index }) => (
            <ModuleCard key={module.id} course={course} module={module} index={index} open={firstPlanned < 0 || index <= firstPlanned} />
          ))}
        </section>
      ))}
    </div>
  )
}
