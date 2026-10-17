import { ArrowRightIcon, CheckCircle2Icon } from "lucide-react"
import { CourseIcon, courseColor } from "@/blocks/course-icon"

import { courses, type FlatLesson, flatLessons } from "@/content"
import { lessonLocked } from "@/progress/gating"
import { useProgress } from "@/progress/store"
import type { Course } from "@switchyard/kit/types"
import { lessonCount, ProgressRing, useCourseProgress } from "@/blocks/status"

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
 * One course in the catalog: an outlined card with the tool's own logo on a tile of its brand
 * colour, what the course covers, and where you are in it.
 *
 * The card is one link, stretched from the title over the whole card by a pseudo-element, so a
 * pointer can hit anywhere and a screen reader still hears one link with the course's name. The
 * brand colour is a custom property on the card, which is what lets the border and the tile pick it
 * up on hover without a second component per course.
 */
function CourseCard({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const next = useContinue(course)
  const complete = p.ready > 0 && p.done >= p.ready
  const share = p.ready ? p.done / p.ready : 0
  return (
    <article
      style={{ "--brand": courseColor(course.icon) } as React.CSSProperties}
      className="group relative flex flex-col gap-4 rounded-2xl border bg-card p-5 transition-colors duration-200 hover:border-[color-mix(in_oklab,var(--brand)_45%,var(--border))] focus-within:border-[color-mix(in_oklab,var(--brand)_45%,var(--border))]"
    >
      <div className="flex items-start justify-between gap-3">
        <span
          className="flex size-11 shrink-0 items-center justify-center rounded-xl border transition-transform duration-200 group-hover:scale-105"
          style={{
            borderColor: "color-mix(in oklab, var(--brand) 30%, transparent)",
            backgroundColor: "color-mix(in oklab, var(--brand) 12%, var(--card))",
          }}
        >
          <CourseIcon icon={course.icon} brand className="size-6" />
        </span>
        <span className="rounded-full border px-2 py-0.5 text-[11px] font-medium text-muted-foreground tabular-nums">{lessonCount(p.ready, p.total)}</span>
      </div>

      <div className="flex flex-col gap-1.5">
        <h3 className="flex items-center gap-1.5 text-base font-semibold tracking-tight">
          <a href={`#/learn/${course.id}`} className="before:absolute before:inset-0 before:rounded-2xl focus-visible:outline-none">
            {course.title}
          </a>
          <ArrowRightIcon className="size-4 -translate-x-1 text-muted-foreground opacity-0 transition duration-200 group-hover:translate-x-0 group-hover:opacity-100" />
        </h3>
        <p className="text-sm leading-6 text-muted-foreground">{course.tagline}</p>
      </div>

      {/* the card's foot: the topics and the standing, level with the card beside it however long
          the tagline above them ran */}
      <div className="mt-auto flex flex-col gap-3.5">
        {course.tags.length > 0 && (
          <ul aria-label="Topics" className="flex flex-wrap gap-1.5">
            {course.tags.map((tag) => (
              <li key={tag} className="rounded-md bg-muted px-1.5 py-0.5 text-[11px] text-muted-foreground">
                {tag}
              </li>
            ))}
          </ul>
        )}
        <div className="flex items-center justify-between gap-3 border-t pt-3.5 text-xs text-muted-foreground">
          <span className="truncate">{course.level}</span>
          {complete ? (
            <span className="flex shrink-0 items-center gap-1.5 font-medium text-success">
              <CheckCircle2Icon className="size-3.5" />
              Complete
            </span>
          ) : p.done > 0 ? (
            <span className="flex shrink-0 items-center gap-1.5">
              <ProgressRing value={share} size={14} stroke={2.5} />
              <span className="font-medium text-foreground tabular-nums">{Math.round(share * 100)}% done</span>
            </span>
          ) : (
            // Nothing done yet. It says so in as many words, rather than showing an empty ring,
            // which reads as a progress display that failed to load.
            <span className="shrink-0">{next ? "Not started" : "Being written"}</span>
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
        <h1 className="max-w-2xl text-3xl font-semibold tracking-tight text-balance md:text-4xl">Learn the tool, not the tutorial.</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Every course here is short lessons you read in minutes, a real terminal wired to a sandbox on your own machine, and exams that grade what you actually
          ran.
        </p>
      </section>

      <section className="flex flex-col gap-4">
        <h2 className="text-lg font-semibold">Courses</h2>
        <div className="grid gap-5 sm:grid-cols-2 lg:grid-cols-3">
          {courses.map((c) => (
            <CourseCard key={c.id} course={c} />
          ))}
        </div>
      </section>
    </div>
  )
}
