import { ArrowRightIcon, CheckIcon, LockIcon, PlusIcon } from "lucide-react"
import { CourseIcon, courseColor } from "@/blocks/course-icon"

import { courses, type FlatLesson, flatLessons } from "@/content"
import { lessonLocked } from "@/progress/gating"
import { progress, useEnrolled, useProgress } from "@/progress/store"
import type { Course } from "@switchyard/kit/types"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { courseHours, LevelBadge } from "@/blocks/course-facts"
import { lessonCount, ProgressBar, useCourseProgress, useEnrolledCourses } from "@/blocks/status"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"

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

/**
 * One course in the catalog, in three bands: the logo on its own, the name and what the course
 * asks of you, and one button across the foot.
 *
 * The button is the whole decision — join the course, or carry on with it — so it is the only
 * thing on the card that is not a fact. The card itself leads to the course's page, by a
 * pseudo-element stretched from the title, so the syllabus is one click away without a second
 * link competing with the button.
 */
function CourseCard({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const next = useContinue(course)
  const enrolled = useEnrolled(course.id)
  const complete = p.ready > 0 && p.done >= p.ready
  // a course still being written is on the shelf, not on sale: it is shown, and nothing on it works
  const locked = course.status !== "published"
  return (
    <article
      style={{ "--brand": courseColor(course.icon) } as React.CSSProperties}
      className={cn(
        "group relative flex flex-col overflow-hidden rounded-2xl border bg-card transition-colors duration-200 focus-within:border-[color-mix(in_oklab,var(--brand)_45%,var(--border))]",
        locked && "opacity-65",
      )}
    >
      <div className="flex h-40 items-center justify-center border-b" style={{ backgroundColor: "color-mix(in oklab, var(--brand) 10%, var(--card))" }}>
        <CourseIcon icon={course.icon} brand className={cn("size-20 transition-transform duration-200", !locked && "group-hover:scale-105")} />
      </div>

      <div className="flex flex-1 flex-col gap-3 border-b p-5">
        <h3 className="text-lg font-semibold tracking-tight">
          {locked ? (
            course.title
          ) : (
            <a href={`#/learn/${course.id}`} className="before:absolute before:inset-0 before:rounded-2xl focus-visible:outline-none">
              {course.title}
            </a>
          )}
        </h3>

        <p className="-mt-1.5 line-clamp-1 text-xs text-muted-foreground">{course.tagline}</p>

        <div className="flex flex-wrap gap-1.5">
          {locked && (
            <Badge variant="outline" size="sm" className="font-medium text-muted-foreground">
              <LockIcon />
              Coming soon
            </Badge>
          )}
          <LevelBadge level={course.level} />
          <Badge variant="secondary" size="sm" className="font-normal tabular-nums">
            {lessonCount(p.ready, p.total)}
          </Badge>
          <Badge variant="secondary" size="sm" className="font-normal tabular-nums">
            ~{courseHours(course)} h
          </Badge>
        </div>

        {enrolled && p.done > 0 && (
          <div className="mt-auto flex flex-col gap-1.5 pt-1">
            <ProgressBar value={p.done / p.ready} label={`${course.title} progress`} />
            <span className="text-xs text-muted-foreground tabular-nums">
              {p.done} of {p.ready} done
            </span>
          </div>
        )}
      </div>

      {/* above the title's stretched link, so the button is what a click on the foot does */}
      <div className="relative z-10 p-4">
        {locked ? (
          <Button variant="outline" className="w-full" disabled>
            Being written
          </Button>
        ) : !enrolled ? (
          <Button variant="outline" className="w-full" onClick={() => progress.enroll(course.id)}>
            <PlusIcon />
            Enroll
          </Button>
        ) : complete ? (
          <Button variant="outline" asChild className="w-full">
            <a href={`#/learn/${course.id}`}>
              <CheckIcon />
              Finished
            </a>
          </Button>
        ) : next ? (
          <Button asChild className="w-full">
            <a href={next.href}>
              {p.done > 0 ? "Continue" : "Start"}
              <ArrowRightIcon />
            </a>
          </Button>
        ) : (
          <Button variant="outline" className="w-full" disabled>
            Being written
          </Button>
        )}
      </div>
    </article>
  )
}

function Grid({ title, list }: { title: string; list: Course[] }) {
  return (
    <section className="flex flex-col gap-4">
      <h2 className="text-sm font-semibold tracking-wide text-muted-foreground uppercase">{title}</h2>
      <div className="grid gap-5 sm:grid-cols-2 lg:grid-cols-3">
        {list.map((c) => (
          <CourseCard key={c.id} course={c} />
        ))}
      </div>
    </section>
  )
}

export function CatalogPage() {
  const mine = useEnrolledCourses()
  const rest = courses.filter((c) => !mine.includes(c))
  return (
    <div className={cn(PAGE, "flex flex-col gap-10 py-10 md:py-14")}>
      <header className="flex flex-col gap-3">
        <h1 className="max-w-2xl text-3xl font-semibold tracking-tight text-balance md:text-4xl">Learn the tool, not the tutorial.</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Short lessons, a real terminal on a sandbox running on your own machine, and exams that grade what you actually ran.
        </p>
      </header>

      {mine.length > 0 && <Grid title="Your courses" list={mine} />}
      {rest.length > 0 && <Grid title={mine.length > 0 ? "More courses" : "Courses"} list={rest} />}
    </div>
  )
}
