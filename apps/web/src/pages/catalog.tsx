import { ArrowRightIcon, CheckCircle2Icon } from "lucide-react"
import { CourseIcon } from "@/blocks/course-icon"
import { CourseFacts } from "@/blocks/course-facts"

import { Button } from "@/ui/button"
import { courses, type FlatLesson, flatLessons } from "@/content"
import { lessonLocked } from "@/progress/gating"
import { useProgress } from "@/progress/store"
import type { Course } from "@switchyard/kit/types"
import { lessonCount, ProgressBar, useCourseProgress } from "@/blocks/status"

/**
 * The lesson to continue with: the last visited one if it is unfinished and open, else the first
 * unfinished one.
 *
 * The lock is why "and open" is in there. Progress saved before lessons opened in order can have
 * last visited a lesson far ahead of the first unfinished one, and this is the card's main button —
 * sending it to a page that says "locked" would be the app's own suggestion failing.
 */
export function useContinue(course: Course) {
  return useProgress((s) => {
    const all = flatLessons(course)
    const open = (l: FlatLesson) => !s.lessons[l.key]?.completed && !lessonLocked(course, l.module.id, l.lesson.id, s)
    const last = all.find((l) => l.key === s.last && open(l))
    const next = last ?? all.find(open)
    return next ? { href: `#/learn/${course.id}/${next.module.id}/${next.lesson.id}`, title: next.lesson.title, started: !!s.lessons[next.key] } : null
  })
}

function CourseCard({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const next = useContinue(course)
  const minutes = course.modules.flatMap((m) => m.lessons).reduce((a, l) => a + (l.minutes ?? 0), 0)
  return (
    <article className="flex flex-col gap-4 rounded-xl border bg-card p-5 shadow-xs">
      <div className="flex flex-col gap-2">
        <h3 className="flex items-center gap-2.5 text-lg font-semibold tracking-tight">
          <CourseIcon icon={course.icon} brand className="size-6" />
          <a href={`#/learn/${course.id}`} className="hover:underline hover:underline-offset-4">
            {course.title}
          </a>
        </h3>
        <p className="text-sm leading-6 text-muted-foreground">{course.tagline}</p>
      </div>
      {/* the card's foot, level with the card beside it */}
      <div className="mt-auto flex flex-col gap-4 border-t pt-4">
        {/* how far along, once there is anything to show */}
        {p.done > 0 && (
          <div className="flex flex-col gap-1.5">
            <ProgressBar value={p.ready ? p.done / p.ready : 0} label={`${course.title} progress`} />
            <p className="text-xs text-muted-foreground tabular-nums">
              {p.done} of {p.ready} lessons done
            </p>
          </div>
        )}
        {/* what the course holds on the left, the way in on the right; on a phone, one above the other */}
        <div className="flex flex-col items-start gap-3 sm:flex-row sm:items-center sm:justify-between">
          <CourseFacts lessons={lessonCount(p.ready, p.total)} hours={minutes / 60} />
          {next ? (
            <Button asChild>
              <a href={next.href}>
                {next.started ? "Continue" : p.done ? "Next lesson" : "Start"}
                <ArrowRightIcon />
              </a>
            </Button>
          ) : (
            // Nothing left to continue with. The button is where the eye goes, and leaving a gap
            // there reads as the card having failed — but "nothing open" is also what a course whose
            // lessons are all still being written looks like, and that one has not been finished by
            // anybody, so it is asked of the counts rather than inferred from the missing lesson.
            p.ready > 0 &&
            p.done >= p.ready && (
              <span className="flex items-center gap-1.5 text-sm font-medium text-success">
                <CheckCircle2Icon className="size-4" />
                Course complete
              </span>
            )
          )}
        </div>
      </div>
    </article>
  )
}

export function CatalogPage() {
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-10 px-5 py-10 md:px-8 md:py-14">
      <section className="flex flex-col gap-3">
        <h1 className="max-w-2xl text-3xl font-semibold tracking-tight text-balance md:text-4xl">Learn infrastructure by running it.</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Short lessons, a terminal wired to a sandbox on your own machine, and exams that check what you really did.
        </p>
      </section>

      <section className="flex flex-col gap-4">
        <h2 className="text-lg font-semibold">Courses</h2>
        <div className="grid gap-4 md:grid-cols-2">
          {courses.map((c) => (
            <CourseCard key={c.id} course={c} />
          ))}
        </div>
      </section>
    </div>
  )
}
